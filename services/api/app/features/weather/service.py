from collections import Counter, defaultdict
from datetime import UTC, date, datetime, timedelta, timezone
from statistics import mean
from typing import Any

import httpx
from fastapi import status
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings, get_settings
from app.core.exceptions import LakbayAPIError
from app.core.provider_usage import ProviderCache, ProviderLimiter
from app.features.destinations.repository import DestinationRepository
from app.features.weather.schemas import (
    CurrentWeatherResponse,
    WeatherCondition,
    WeatherForecastDay,
    WeatherForecastResponse,
)


_weather_cache = ProviderCache()
_weather_limiter = ProviderLimiter()
_stale_weather_cache: dict[str, dict[str, Any]] = {}
_MANILA_TZ = timezone(timedelta(hours=8))


class WeatherService:
    def __init__(self, session: AsyncSession, settings: Settings | None = None) -> None:
        self.destinations = DestinationRepository(session)
        self.settings = settings or get_settings()

    async def current_weather(
        self,
        *,
        lat: float,
        lng: float,
    ) -> CurrentWeatherResponse:
        if not self.settings.openweather_api_key:
            current, _ = await self._free_weather(lat=lat, lng=lng, days=1)
            return current
        try:
            payload = await self._openweather_get(
                "/weather",
                lat=lat,
                lng=lng,
            )
            return _current_response(payload, fallback_lat=lat, fallback_lng=lng)
        except LakbayAPIError as exc:
            if exc.status_code == 429:
                raise
            current, _ = await self._free_weather(lat=lat, lng=lng, days=1)
            return current

    async def forecast(
        self,
        *,
        lat: float,
        lng: float,
        days: int = 5,
    ) -> WeatherForecastResponse:
        if not self.settings.openweather_api_key or days > 5:
            _, fc = await self._free_weather(lat=lat, lng=lng, days=days)
            return fc
        try:
            current = await self.current_weather(lat=lat, lng=lng)
            payload = await self._openweather_get(
                "/forecast",
                lat=lat,
                lng=lng,
                extra_params={"cnt": min(days * 8, 40)},
            )
            return _forecast_response(
                payload,
                fallback_lat=lat,
                fallback_lng=lng,
                days=days,
                current=current,
            )
        except LakbayAPIError as exc:
            if exc.status_code == 429:
                raise
            _, fc = await self._free_weather(lat=lat, lng=lng, days=days)
            return fc

    async def _free_weather(
        self,
        *,
        lat: float,
        lng: float,
        days: int,
    ) -> tuple[CurrentWeatherResponse, WeatherForecastResponse]:
        om_key = repr(("open-meteo", round(lat, 2), round(lng, 2)))
        met_key = repr(("met-no", round(lat, 2), round(lng, 2)))
        try:
            payload = await self._open_meteo_get(lat=lat, lng=lng, days=days)
            current = _open_meteo_current_response(payload, fallback_lat=lat, fallback_lng=lng)
            fc = _open_meteo_forecast_response(
                payload,
                fallback_lat=lat,
                fallback_lng=lng,
                days=days,
                current=current,
            )
            return current, fc
        except LakbayAPIError as om_exc:
            try:
                met_payload = await self._met_no_get(lat=lat, lng=lng)
                current = _met_no_current_response(met_payload, fallback_lat=lat, fallback_lng=lng)
                fc = _met_no_forecast_response(
                    met_payload,
                    fallback_lat=lat,
                    fallback_lng=lng,
                    days=days,
                    current=current,
                )
                return current, fc
            except LakbayAPIError:
                stale_om = _stale_weather_cache.get(om_key)
                if stale_om is not None:
                    current = _open_meteo_current_response(stale_om, fallback_lat=lat, fallback_lng=lng)
                    fc = _open_meteo_forecast_response(
                        stale_om,
                        fallback_lat=lat,
                        fallback_lng=lng,
                        days=days,
                        current=current,
                    )
                    return _mark_stale(current, fc)
                stale_met = _stale_weather_cache.get(met_key)
                if stale_met is not None:
                    current = _met_no_current_response(stale_met, fallback_lat=lat, fallback_lng=lng)
                    fc = _met_no_forecast_response(
                        stale_met,
                        fallback_lat=lat,
                        fallback_lng=lng,
                        days=days,
                        current=current,
                    )
                    return _mark_stale(current, fc)
                raise om_exc

    async def destination_weather(
        self,
        *,
        destination_id: int,
        days: int = 5,
    ) -> WeatherForecastResponse:
        destination = await self.destinations.get_by_id(destination_id)
        if destination is None:
            raise LakbayAPIError(
                "Destination was not found.",
                code="destination_not_found",
                status_code=status.HTTP_404_NOT_FOUND,
            )

        forecast = await self.forecast(
            lat=float(destination.lat),
            lng=float(destination.lng),
            days=days,
        )
        forecast.location_name = destination.name
        if forecast.current is not None:
            forecast.current.location_name = destination.name
        return forecast

    async def _openweather_get(
        self,
        path: str,
        *,
        lat: float,
        lng: float,
        extra_params: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        if not self.settings.openweather_api_key:
            raise LakbayAPIError(
                "OPENWEATHER_API_KEY is not configured.",
                code="openweather_not_configured",
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            )

        params: dict[str, Any] = {
            "lat": lat,
            "lon": lng,
            "appid": self.settings.openweather_api_key,
            "units": self.settings.openweather_units,
            "lang": self.settings.openweather_lang,
        }
        if extra_params:
            params.update(extra_params)

        cache_key = repr((self.settings.openweather_base_url, path, lat, lng,
                          self.settings.openweather_units, self.settings.openweather_lang,
                          tuple(sorted((extra_params or {}).items()))))
        cached = _weather_cache.get(cache_key)
        if cached is not None:
            return cached

        _weather_limiter.reserve_many(
            [
                ("openweather:minute", self.settings.openweather_requests_per_minute, 60, 1),
                ("openweather:30-days", self.settings.openweather_requests_per_30_days, 30 * 86400, 1),
            ],
            code="openweather_rate_limit_exceeded",
            message="Weather is busy. Please try again shortly.",
        )

        try:
            async with httpx.AsyncClient(
                base_url=self.settings.openweather_base_url.rstrip("/"),
                timeout=self.settings.openweather_request_timeout_seconds,
            ) as client:
                response = await client.get(path, params=params)
        except httpx.RequestError as exc:
            raise LakbayAPIError(
                "OpenWeather request failed.",
                code="openweather_request_failed",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

        if response.status_code == 429:
            raw_retry_after = response.headers.get("retry-after", "60")
            try:
                retry_after = max(1, int(raw_retry_after))
            except ValueError:
                retry_after = 60
            raise LakbayAPIError(
                "OpenWeather rate limit reached. Please try again shortly.",
                code="openweather_rate_limit_exceeded",
                status_code=429,
                details={"retry_after_seconds": retry_after},
                headers={"Retry-After": str(retry_after)},
            )

        if response.status_code >= 400:
            raise LakbayAPIError(
                _openweather_error_message(response),
                code="openweather_error",
                status_code=status.HTTP_502_BAD_GATEWAY,
                details={"status_code": response.status_code},
            )

        try:
            body = response.json()
        except ValueError as exc:
            raise LakbayAPIError(
                "OpenWeather returned an invalid JSON response.",
                code="openweather_invalid_response",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

        if not isinstance(body, dict):
            raise LakbayAPIError(
                "OpenWeather response shape was not recognized.",
                code="openweather_invalid_response",
                status_code=status.HTTP_502_BAD_GATEWAY,
            )

        ttl = (self.settings.openweather_current_cache_seconds if path == "/weather"
               else self.settings.openweather_forecast_cache_seconds)
        _weather_cache.put(cache_key, body, ttl_seconds=ttl)
        return body

    async def _open_meteo_get(
        self,
        *,
        lat: float,
        lng: float,
        days: int,
    ) -> dict[str, Any]:
        forecast_days = max(1, min(days, 16))
        lat_key, lng_key = round(lat, 2), round(lng, 2)
        cache_key = repr(("open-meteo", lat_key, lng_key, forecast_days))
        cached = _weather_cache.get(cache_key)
        if cached is not None:
            return cached

        params = {
            "latitude": lat,
            "longitude": lng,
            "current": (
                "temperature_2m,relative_humidity_2m,apparent_temperature,"
                "rain,weather_code,cloud_cover,wind_speed_10m"
            ),
            "daily": (
                "weather_code,temperature_2m_max,temperature_2m_min,"
                "precipitation_probability_max"
            ),
            "timezone": "Asia/Manila",
            "forecast_days": forecast_days,
            "wind_speed_unit": "ms",
        }
        try:
            async with httpx.AsyncClient(
                base_url="https://api.open-meteo.com",
                timeout=self.settings.openweather_request_timeout_seconds,
            ) as client:
                response = await client.get("/v1/forecast", params=params)
        except httpx.RequestError as exc:
            raise LakbayAPIError(
                "Weather provider request failed.",
                code="open_meteo_request_failed",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

        if response.status_code >= 400:
            raise LakbayAPIError(
                "Open-Meteo fallback rejected the request.",
                code="open_meteo_error",
                status_code=status.HTTP_502_BAD_GATEWAY,
                details={"status_code": response.status_code},
            )

        try:
            body = response.json()
        except ValueError as exc:
            raise LakbayAPIError(
                "Open-Meteo returned an invalid JSON response.",
                code="open_meteo_invalid_response",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

        if not isinstance(body, dict):
            raise LakbayAPIError(
                "Open-Meteo response shape was not recognized.",
                code="open_meteo_invalid_response",
                status_code=status.HTTP_502_BAD_GATEWAY,
            )

        _weather_cache.put(
            cache_key,
            body,
            ttl_seconds=self.settings.openweather_current_cache_seconds,
        )
        stale_key = repr(("open-meteo", lat_key, lng_key))
        existing_stale = _stale_weather_cache.get(stale_key)
        existing_days = len(((existing_stale or {}).get("daily") or {}).get("time") or [])
        incoming_days = len((body.get("daily") or {}).get("time") or [])
        if existing_stale is None or incoming_days >= existing_days:
            _stale_weather_cache[stale_key] = body
        return body

    async def _met_no_get(
        self,
        *,
        lat: float,
        lng: float,
    ) -> dict[str, Any]:
        lat_key, lng_key = round(lat, 2), round(lng, 2)
        cache_key = repr(("met-no", lat_key, lng_key))
        cached = _weather_cache.get(cache_key)
        if cached is not None:
            return cached

        try:
            async with httpx.AsyncClient(
                base_url="https://api.met.no",
                timeout=self.settings.openweather_request_timeout_seconds,
            ) as client:
                response = await client.get(
                    "/weatherapi/locationforecast/2.0/compact",
                    params={"lat": round(lat, 4), "lon": round(lng, 4)},
                    headers={"User-Agent": "LakbayTravelAPI/1.0 (+https://lakbay.app)"},
                )
        except httpx.RequestError as exc:
            raise LakbayAPIError(
                "MET Norway weather request failed.",
                code="met_no_request_failed",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

        if response.status_code >= 400:
            raise LakbayAPIError(
                "MET Norway fallback rejected the request.",
                code="met_no_error",
                status_code=status.HTTP_502_BAD_GATEWAY,
                details={"status_code": response.status_code},
            )

        try:
            body = response.json()
        except ValueError as exc:
            raise LakbayAPIError(
                "MET Norway returned an invalid JSON response.",
                code="met_no_invalid_response",
                status_code=status.HTTP_502_BAD_GATEWAY,
            ) from exc

        timeseries = ((body.get("properties") or {}).get("timeseries")
                      if isinstance(body, dict) and isinstance(body.get("properties"), dict)
                      else None)
        if not isinstance(timeseries, list) or not timeseries:
            raise LakbayAPIError(
                "MET Norway response shape was not recognized.",
                code="met_no_invalid_response",
                status_code=status.HTTP_502_BAD_GATEWAY,
            )

        _weather_cache.put(
            cache_key,
            body,
            ttl_seconds=self.settings.openweather_current_cache_seconds,
        )
        _stale_weather_cache[cache_key] = body
        return body


def _current_response(
    payload: dict[str, Any],
    *,
    fallback_lat: float,
    fallback_lng: float,
) -> CurrentWeatherResponse:
    coord = payload.get("coord") if isinstance(payload.get("coord"), dict) else {}
    main = payload.get("main") if isinstance(payload.get("main"), dict) else {}
    wind = payload.get("wind") if isinstance(payload.get("wind"), dict) else {}
    clouds = payload.get("clouds") if isinstance(payload.get("clouds"), dict) else {}
    rain = payload.get("rain") if isinstance(payload.get("rain"), dict) else {}
    condition = _condition_from(payload)

    return CurrentWeatherResponse(
        location_name=payload.get("name"),
        lat=_float(coord.get("lat"), fallback=fallback_lat),
        lng=_float(coord.get("lon"), fallback=fallback_lng),
        observed_at=_datetime_from_unix(payload.get("dt")),
        temp_c=_float_or_none(main.get("temp")),
        feels_like_c=_float_or_none(main.get("feels_like")),
        temp_min_c=_float_or_none(main.get("temp_min")),
        temp_max_c=_float_or_none(main.get("temp_max")),
        humidity_percent=_int_or_none(main.get("humidity")),
        wind_speed_mps=_float_or_none(wind.get("speed")),
        clouds_percent=_int_or_none(clouds.get("all")),
        rain_1h_mm=_float_or_none(rain.get("1h")),
        condition=condition,
        advisory=_advisory(condition.main, _float_or_none(main.get("temp")), _int_or_none(main.get("humidity")), _float_or_none(wind.get("speed")), _float_or_none(rain.get("1h")), None),
    )


def _forecast_response(
    payload: dict[str, Any],
    *,
    fallback_lat: float,
    fallback_lng: float,
    days: int,
    current: CurrentWeatherResponse | None,
) -> WeatherForecastResponse:
    city = payload.get("city") if isinstance(payload.get("city"), dict) else {}
    coord = city.get("coord") if isinstance(city.get("coord"), dict) else {}
    grouped: dict[date, list[dict[str, Any]]] = defaultdict(list)

    raw_items = payload.get("list") if isinstance(payload.get("list"), list) else []
    for item in raw_items:
        if not isinstance(item, dict):
            continue
        timestamp = _datetime_from_unix(item.get("dt"))
        if timestamp is None:
            continue
        grouped[timestamp.date()].append(item)

    forecast_days = []
    for forecast_date in sorted(grouped.keys())[:days]:
        forecast_days.append(_forecast_day(forecast_date, grouped[forecast_date]))

    return WeatherForecastResponse(
        location_name=city.get("name") or payload.get("name"),
        lat=_float(coord.get("lat"), fallback=fallback_lat),
        lng=_float(coord.get("lon"), fallback=fallback_lng),
        days=forecast_days,
        current=current,
    )


def _forecast_day(forecast_date: date, items: list[dict[str, Any]]) -> WeatherForecastDay:
    temps = [_float_or_none((item.get("main") or {}).get("temp")) for item in items]
    temps = [temp for temp in temps if temp is not None]
    pop_values = [_float(item.get("pop"), fallback=0.0) for item in items]
    condition = _dominant_condition(items)
    rain_chance = int(round(max(pop_values, default=0.0) * 100))
    temp_avg = round(mean(temps), 1) if temps else None
    temp_min = round(min(temps), 1) if temps else None
    temp_max = round(max(temps), 1) if temps else None

    return WeatherForecastDay(
        date=forecast_date,
        temp_min_c=temp_min,
        temp_max_c=temp_max,
        temp_avg_c=temp_avg,
        rain_chance_percent=rain_chance,
        condition=condition,
        advisory=_advisory(condition.main, temp_avg, None, None, None, rain_chance),
    )


def _dominant_condition(items: list[dict[str, Any]]) -> WeatherCondition:
    conditions = [_condition_from(item) for item in items]
    if not conditions:
        return WeatherCondition(main="Unknown", description="No forecast", icon=None)

    counts = Counter(condition.main for condition in conditions)
    dominant_main = counts.most_common(1)[0][0]
    for condition in conditions:
        if condition.main == dominant_main:
            return condition
    return conditions[0]


def _condition_from(payload: dict[str, Any]) -> WeatherCondition:
    weather = payload.get("weather")
    if isinstance(weather, list) and weather and isinstance(weather[0], dict):
        first = weather[0]
        return WeatherCondition(
            code=_int_or_none(first.get("id")),
            main=first.get("main") or "Unknown",
            description=first.get("description") or "No description",
            icon=first.get("icon"),
        )
    return WeatherCondition(main="Unknown", description="No description", icon=None)


def _advisory(
    condition_main: str,
    temp_c: float | None,
    humidity: int | None,
    wind_speed: float | None,
    rain_1h: float | None,
    rain_chance: int | None,
) -> str:
    lower = condition_main.lower()
    if rain_1h and rain_1h > 0:
        return "Rain is active now. Bring rain gear and keep a backup indoor plan."
    if rain_chance is not None and rain_chance >= 70:
        return "High rain chance. Prefer indoor stops, museums, cafes, or flexible routes."
    if "thunder" in lower:
        return "Thunderstorm risk. Avoid exposed hikes, water activities, and boat travel."
    if "rain" in lower or "drizzle" in lower:
        return "Wet weather possible. Pack an umbrella and protect electronics."
    if wind_speed is not None and wind_speed >= 10:
        return "Windy conditions. Be careful with sea crossings and exposed viewpoints."
    if temp_c is not None and temp_c >= 33:
        return "Hot day. Start early, hydrate often, and schedule shaded breaks."
    if humidity is not None and humidity >= 85:
        return "Humid conditions. Choose lighter activities and carry water."
    if "clear" in lower:
        return "Clear weather. Good for outdoor sightseeing and photo stops."
    return "Weather looks manageable. Keep plans flexible and check again before leaving."


def _openweather_error_message(response: httpx.Response) -> str:
    try:
        body = response.json()
        message = body.get("message")
        if isinstance(message, str) and message:
            return message
    except ValueError:
        pass
    return "OpenWeather rejected the request."


def _datetime_from_unix(value: Any) -> datetime | None:
    parsed = _int_or_none(value)
    if parsed is None:
        return None
    return datetime.fromtimestamp(parsed, tz=UTC)


def _float(value: Any, *, fallback: float) -> float:
    parsed = _float_or_none(value)
    return fallback if parsed is None else parsed


def _float_or_none(value: Any) -> float | None:
    if isinstance(value, (int, float)):
        return float(value)
    if isinstance(value, str):
        try:
            return float(value)
        except ValueError:
            return None
    return None


def _int_or_none(value: Any) -> int | None:
    if isinstance(value, int):
        return value
    if isinstance(value, float):
        return int(value)
    if isinstance(value, str):
        try:
            return int(float(value))
        except ValueError:
            return None
    return None


def _wmo_condition(code: int | None) -> WeatherCondition:
    if code == 0:
        return WeatherCondition(code=code, main="Clear", description="clear sky", icon="01d")
    if code in (1, 2):
        return WeatherCondition(code=code, main="Clouds", description="partly cloudy", icon="02d")
    if code == 3:
        return WeatherCondition(code=code, main="Clouds", description="overcast clouds", icon="04d")
    if code in (45, 48):
        return WeatherCondition(code=code, main="Mist", description="misty highland fog", icon="50d")
    if code in (51, 53, 55, 56, 57):
        return WeatherCondition(code=code, main="Drizzle", description="light drizzle", icon="09d")
    if code in (61, 80):
        return WeatherCondition(code=code, main="Rain", description="light rain showers", icon="10d")
    if code in (63, 81):
        return WeatherCondition(code=code, main="Rain", description="moderate rain", icon="10d")
    if code in (65, 66, 67, 82):
        return WeatherCondition(code=code, main="Rain", description="heavy rain", icon="10d")
    if code in (95, 96, 99):
        return WeatherCondition(code=code, main="Thunderstorm", description="thunderstorm", icon="11d")
    return WeatherCondition(code=code, main="Clouds", description="partly cloudy", icon="03d")


def _open_meteo_current_response(
    payload: dict[str, Any],
    *,
    fallback_lat: float,
    fallback_lng: float,
) -> CurrentWeatherResponse:
    current = payload.get("current") if isinstance(payload.get("current"), dict) else {}
    condition = _wmo_condition(_int_or_none(current.get("weather_code")))
    temp_c = _float_or_none(current.get("temperature_2m"))
    humidity = _int_or_none(current.get("relative_humidity_2m"))
    wind_speed = _float_or_none(current.get("wind_speed_10m"))
    rain_1h = _float_or_none(current.get("rain"))
    observed_at = None
    raw_time = current.get("time")
    if isinstance(raw_time, str) and raw_time:
        try:
            observed_at = datetime.fromisoformat(raw_time)
        except ValueError:
            observed_at = None

    return CurrentWeatherResponse(
        provider="open-meteo",
        location_name=None,
        lat=_float(payload.get("latitude"), fallback=fallback_lat),
        lng=_float(payload.get("longitude"), fallback=fallback_lng),
        observed_at=observed_at,
        temp_c=temp_c,
        feels_like_c=_float_or_none(current.get("apparent_temperature")),
        temp_min_c=None,
        temp_max_c=None,
        humidity_percent=humidity,
        wind_speed_mps=wind_speed,
        clouds_percent=_int_or_none(current.get("cloud_cover")),
        rain_1h_mm=rain_1h,
        condition=condition,
        advisory=_advisory(condition.main, temp_c, humidity, wind_speed, rain_1h, None),
    )


def _open_meteo_forecast_response(
    payload: dict[str, Any],
    *,
    fallback_lat: float,
    fallback_lng: float,
    days: int,
    current: CurrentWeatherResponse | None,
) -> WeatherForecastResponse:
    daily = payload.get("daily") if isinstance(payload.get("daily"), dict) else {}
    dates = daily.get("time") if isinstance(daily.get("time"), list) else []
    codes = daily.get("weather_code") if isinstance(daily.get("weather_code"), list) else []
    max_temps = daily.get("temperature_2m_max") if isinstance(daily.get("temperature_2m_max"), list) else []
    min_temps = daily.get("temperature_2m_min") if isinstance(daily.get("temperature_2m_min"), list) else []
    rain_probs = (
        daily.get("precipitation_probability_max")
        if isinstance(daily.get("precipitation_probability_max"), list)
        else []
    )

    forecast_days: list[WeatherForecastDay] = []
    for idx, raw_date in enumerate(dates[:days]):
        if not isinstance(raw_date, str):
            continue
        try:
            forecast_date = date.fromisoformat(raw_date)
        except ValueError:
            continue
        code = _int_or_none(codes[idx]) if idx < len(codes) else None
        condition = _wmo_condition(code)
        temp_min = _float_or_none(min_temps[idx]) if idx < len(min_temps) else None
        temp_max = _float_or_none(max_temps[idx]) if idx < len(max_temps) else None
        temp_avg = (
            round((temp_min + temp_max) / 2.0, 1)
            if temp_min is not None and temp_max is not None
            else (temp_max or temp_min)
        )
        raw_prob = _int_or_none(rain_probs[idx]) if idx < len(rain_probs) else None
        rain_chance = max(0, min(100, raw_prob)) if raw_prob is not None else None
        forecast_days.append(
            WeatherForecastDay(
                date=forecast_date,
                temp_min_c=round(temp_min, 1) if temp_min is not None else None,
                temp_max_c=round(temp_max, 1) if temp_max is not None else None,
                temp_avg_c=temp_avg,
                rain_chance_percent=rain_chance,
                condition=condition,
                advisory=_advisory(condition.main, temp_avg, None, None, None, rain_chance),
            )
        )

    return WeatherForecastResponse(
        provider="open-meteo",
        location_name=None,
        lat=_float(payload.get("latitude"), fallback=fallback_lat),
        lng=_float(payload.get("longitude"), fallback=fallback_lng),
        days=forecast_days,
        current=current,
    )


def _mark_stale(
    current: CurrentWeatherResponse,
    fc: WeatherForecastResponse,
    *,
    today: date | None = None,
) -> tuple[CurrentWeatherResponse, WeatherForecastResponse]:
    """Flag saved weather as stale and drop forecast days that have passed."""
    local_today = today or datetime.now(_MANILA_TZ).date()
    current = current.model_copy(update={"is_stale": True})
    fc = fc.model_copy(
        update={
            "is_stale": True,
            "current": current,
            "days": [day for day in fc.days if day.date >= local_today],
        }
    )
    return current, fc


def _met_no_symbol_condition(symbol_code: str | None) -> WeatherCondition:
    code = (symbol_code or "").lower()
    if "thunder" in code:
        return WeatherCondition(main="Thunderstorm", description="thunderstorm", icon="11d")
    if "heavyrain" in code:
        return WeatherCondition(main="Rain", description="heavy rain", icon="10d")
    if "lightrain" in code or "rainshowers" in code:
        return WeatherCondition(main="Rain", description="light rain showers", icon="10d")
    if "rain" in code:
        return WeatherCondition(main="Rain", description="moderate rain", icon="10d")
    if "fog" in code:
        return WeatherCondition(main="Mist", description="misty highland fog", icon="50d")
    if "clearsky" in code:
        return WeatherCondition(main="Clear", description="clear sky", icon="01d")
    if "fair" in code or "partlycloudy" in code:
        return WeatherCondition(main="Clouds", description="partly cloudy", icon="02d")
    if "cloudy" in code:
        return WeatherCondition(main="Clouds", description="overcast clouds", icon="04d")
    return WeatherCondition(main="Clouds", description="partly cloudy", icon="03d")


def _met_no_symbol_and_rain(entry_data: dict[str, Any]) -> tuple[str | None, float | None]:
    for horizon in ("next_1_hours", "next_6_hours", "next_12_hours"):
        block = entry_data.get(horizon)
        if not isinstance(block, dict):
            continue
        summary = block.get("summary") if isinstance(block.get("summary"), dict) else {}
        details = block.get("details") if isinstance(block.get("details"), dict) else {}
        symbol = summary.get("symbol_code") if isinstance(summary.get("symbol_code"), str) else None
        rain = _float_or_none(details.get("precipitation_amount"))
        if symbol is not None or rain is not None:
            return symbol, rain
    return None, None


def _met_no_current_response(
    payload: dict[str, Any],
    *,
    fallback_lat: float,
    fallback_lng: float,
) -> CurrentWeatherResponse:
    props = payload.get("properties") if isinstance(payload.get("properties"), dict) else {}
    timeseries = props.get("timeseries") if isinstance(props.get("timeseries"), list) else []
    first = timeseries[0] if timeseries and isinstance(timeseries[0], dict) else {}
    data = first.get("data") if isinstance(first.get("data"), dict) else {}
    instant = data.get("instant") if isinstance(data.get("instant"), dict) else {}
    details = instant.get("details") if isinstance(instant.get("details"), dict) else {}

    symbol, rain_1h = _met_no_symbol_and_rain(data)
    condition = _met_no_symbol_condition(symbol)
    temp_c = _float_or_none(details.get("air_temperature"))
    humidity = _int_or_none(details.get("relative_humidity"))
    wind_speed = _float_or_none(details.get("wind_speed"))
    clouds = _int_or_none(details.get("cloud_area_fraction"))

    observed_at = None
    raw_time = first.get("time")
    if isinstance(raw_time, str) and raw_time:
        try:
            observed_at = datetime.fromisoformat(raw_time.replace("Z", "+00:00"))
        except ValueError:
            observed_at = None

    geom = payload.get("geometry") if isinstance(payload.get("geometry"), dict) else {}
    coords = geom.get("coordinates") if isinstance(geom.get("coordinates"), list) else []
    lng = _float(coords[0], fallback=fallback_lng) if len(coords) >= 2 else fallback_lng
    lat = _float(coords[1], fallback=fallback_lat) if len(coords) >= 2 else fallback_lat

    return CurrentWeatherResponse(
        provider="met-no",
        location_name=None,
        lat=lat,
        lng=lng,
        observed_at=observed_at,
        temp_c=temp_c,
        feels_like_c=None,
        temp_min_c=None,
        temp_max_c=None,
        humidity_percent=humidity,
        wind_speed_mps=wind_speed,
        clouds_percent=clouds,
        rain_1h_mm=rain_1h,
        condition=condition,
        advisory=_advisory(condition.main, temp_c, humidity, wind_speed, rain_1h, None),
    )


def _met_no_forecast_response(
    payload: dict[str, Any],
    *,
    fallback_lat: float,
    fallback_lng: float,
    days: int,
    current: CurrentWeatherResponse | None,
) -> WeatherForecastResponse:
    props = payload.get("properties") if isinstance(payload.get("properties"), dict) else {}
    timeseries = props.get("timeseries") if isinstance(props.get("timeseries"), list) else []

    grouped_temps: dict[date, list[float]] = defaultdict(list)
    grouped_conditions: dict[date, list[WeatherCondition]] = defaultdict(list)

    for entry in timeseries:
        if not isinstance(entry, dict):
            continue
        raw_time = entry.get("time")
        if not isinstance(raw_time, str):
            continue
        try:
            dt = datetime.fromisoformat(raw_time.replace("Z", "+00:00"))
        except ValueError:
            continue
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=UTC)
        local_date = dt.astimezone(_MANILA_TZ).date()

        data = entry.get("data") if isinstance(entry.get("data"), dict) else {}
        instant = data.get("instant") if isinstance(data.get("instant"), dict) else {}
        details = instant.get("details") if isinstance(instant.get("details"), dict) else {}
        temp = _float_or_none(details.get("air_temperature"))
        if temp is not None:
            grouped_temps[local_date].append(temp)
        symbol, _ = _met_no_symbol_and_rain(data)
        grouped_conditions[local_date].append(_met_no_symbol_condition(symbol))

    forecast_days: list[WeatherForecastDay] = []
    for forecast_date in sorted(grouped_conditions.keys())[:days]:
        temps = grouped_temps.get(forecast_date, [])
        conds = grouped_conditions[forecast_date]
        counts = Counter(c.main for c in conds)
        dominant_main = counts.most_common(1)[0][0]
        condition = next((c for c in conds if c.main == dominant_main), conds[0])

        temp_min = round(min(temps), 1) if temps else None
        temp_max = round(max(temps), 1) if temps else None
        temp_avg = round(mean(temps), 1) if temps else None
        # MET Norway's compact forecast has rain amounts but no probability, so no
        # rain chance is given rather than one guessed from the weather symbol.
        rain_chance = None

        forecast_days.append(
            WeatherForecastDay(
                date=forecast_date,
                temp_min_c=temp_min,
                temp_max_c=temp_max,
                temp_avg_c=temp_avg,
                rain_chance_percent=rain_chance,
                condition=condition,
                advisory=_advisory(condition.main, temp_avg, None, None, None, rain_chance),
            )
        )

    geom = payload.get("geometry") if isinstance(payload.get("geometry"), dict) else {}
    coords = geom.get("coordinates") if isinstance(geom.get("coordinates"), list) else []
    lng = _float(coords[0], fallback=fallback_lng) if len(coords) >= 2 else fallback_lng
    lat = _float(coords[1], fallback=fallback_lat) if len(coords) >= 2 else fallback_lat

    return WeatherForecastResponse(
        provider="met-no",
        location_name=None,
        lat=lat,
        lng=lng,
        days=forecast_days,
        current=current,
    )
