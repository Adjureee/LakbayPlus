import asyncio
from datetime import datetime, timedelta, timezone

import httpx
import pytest

from app.core.config import Settings
from app.core.exceptions import LakbayAPIError
from app.features.weather.service import (
    WeatherService,
    _stale_weather_cache,
    _weather_cache,
    _weather_limiter,
)


@pytest.fixture(autouse=True)
def clear_weather_guards():
    _weather_cache.clear()
    _weather_limiter.clear()
    _stale_weather_cache.clear()
    yield
    _weather_cache.clear()
    _weather_limiter.clear()
    _stale_weather_cache.clear()


def _mock_weather(monkeypatch, responses):
    calls = []

    def handler(request):
        path = request.url.path.removeprefix("/data/2.5")
        calls.append(path)
        return httpx.Response(200, json=responses[path])

    transport = httpx.MockTransport(handler)
    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=transport, **kwargs),
    )
    return calls


def test_current_weather_cache_saves_provider_calls_and_misses_are_limited(monkeypatch):
    calls = _mock_weather(monkeypatch, {"/weather": {"weather": [{"main": "Clear"}]}})
    settings = Settings(
        _env_file=None,
        openweather_api_key="test-key",
        openweather_requests_per_minute=1,
        openweather_current_cache_seconds=600,
    )
    service = WeatherService(None, settings)

    first = asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    second = asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    assert first.condition.main == second.condition.main == "Clear"
    assert calls == ["/weather"]

    with pytest.raises(LakbayAPIError) as error:
        asyncio.run(service.current_weather(lat=7.074, lng=125.6128))
    assert error.value.status_code == 429
    assert error.value.code == "openweather_rate_limit_exceeded"
    assert int(error.value.headers["Retry-After"]) >= 1
    assert calls == ["/weather"]


def test_forecast_caches_both_provider_responses(monkeypatch):
    calls = _mock_weather(
        monkeypatch,
        {
            "/weather": {"weather": [{"main": "Clear"}]},
            "/forecast": {"list": [], "city": {"name": "Davao City"}},
        },
    )
    settings = Settings(
        _env_file=None,
        openweather_api_key="test-key",
        openweather_requests_per_minute=2,
    )
    service = WeatherService(None, settings)

    asyncio.run(service.forecast(lat=7.0731, lng=125.6128))
    asyncio.run(service.forecast(lat=7.0731, lng=125.6128))
    assert calls == ["/weather", "/forecast"]


def test_provider_429_is_forwarded_with_retry_time(monkeypatch):
    calls = []

    def handler(request):
        calls.append(request)
        return httpx.Response(429, headers={"retry-after": "9"})

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    service = WeatherService(None, Settings(_env_file=None, openweather_api_key="test-key"))

    with pytest.raises(LakbayAPIError) as error:
        asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    assert error.value.status_code == 429
    assert error.value.headers["Retry-After"] == "9"
    assert len(calls) == 1


def test_rolling_30_day_weather_budget_blocks_provider_call(monkeypatch):
    calls = _mock_weather(monkeypatch, {"/weather": {"weather": [{"main": "Clear"}]}})
    settings = Settings(
        _env_file=None,
        openweather_api_key="test-key",
        openweather_requests_per_minute=45,
        openweather_requests_per_30_days=2,
        openweather_current_cache_seconds=0,
    )
    service = WeatherService(None, settings)

    asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    with pytest.raises(LakbayAPIError) as error:
        asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    assert error.value.status_code == 429
    assert len(calls) == 2


def test_open_meteo_fallback_used_when_openweather_key_missing(monkeypatch):
    calls = []

    def handler(request):
        calls.append((request.url.host, request.url.path))
        return httpx.Response(
            200,
            json={
                "latitude": 7.0731,
                "longitude": 125.6128,
                "current": {
                    "time": "2026-11-15T14:00",
                    "temperature_2m": 31.2,
                    "relative_humidity_2m": 74,
                    "apparent_temperature": 34.5,
                    "rain": 0.0,
                    "weather_code": 2,
                    "cloud_cover": 35,
                    "wind_speed_10m": 3.4,
                },
                "daily": {
                    "time": ["2026-11-15", "2026-11-16"],
                    "weather_code": [2, 61],
                    "temperature_2m_max": [32.0, 29.5],
                    "temperature_2m_min": [25.0, 24.0],
                    "precipitation_probability_max": [20, 80],
                },
            },
        )

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    service = WeatherService(None, Settings(_env_file=None, openweather_api_key=None))

    forecast = asyncio.run(service.forecast(lat=7.0731, lng=125.6128, days=2))
    assert forecast.provider == "open-meteo"
    assert forecast.current is not None
    assert forecast.current.provider == "open-meteo"
    assert forecast.current.temp_c == 31.2
    assert len(forecast.days) == 2
    assert forecast.days[1].rain_chance_percent == 80
    assert calls == [("api.open-meteo.com", "/v1/forecast")]


def test_weather_endpoints_allow_guest_access_and_16_day_open_meteo(client, monkeypatch):
    from datetime import date, timedelta

    monkeypatch.setenv("OPENWEATHER_API_KEY", "")
    from app.core.config import get_settings

    get_settings.cache_clear()

    today = date(2026, 12, 5)
    dates = [(today + timedelta(days=i)).isoformat() for i in range(16)]

    def handler(request):
        return httpx.Response(
            200,
            json={
                "latitude": 7.0731,
                "longitude": 125.6128,
                "current": {
                    "time": "2026-12-05T14:00",
                    "temperature_2m": 30.0,
                    "relative_humidity_2m": 72,
                    "apparent_temperature": 33.0,
                    "rain": 0.0,
                    "weather_code": 1,
                    "cloud_cover": 25,
                    "wind_speed_10m": 2.8,
                },
                "daily": {
                    "time": dates,
                    "weather_code": [1] * 16,
                    "temperature_2m_max": [32.0] * 16,
                    "temperature_2m_min": [24.0] * 16,
                    "precipitation_probability_max": [20] * 16,
                },
            },
        )

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )

    cur_resp = client.get("/api/v1/weather/current?lat=7.0731&lng=125.6128")
    assert cur_resp.status_code == 200, cur_resp.text
    assert cur_resp.json()["provider"] == "open-meteo"

    fc_resp = client.get("/api/v1/weather/forecast?lat=7.0731&lng=125.6128&days=16")
    assert fc_resp.status_code == 200, fc_resp.text
    assert len(fc_resp.json()["days"]) == 16
    get_settings.cache_clear()


def _sample_met_no_payload():
    return {
        "geometry": {"type": "Point", "coordinates": [125.61, 7.07, 10]},
        "properties": {
            "timeseries": [
                {
                    "time": "2026-12-06T04:00:00Z",
                    "data": {
                        "instant": {
                            "details": {
                                "air_temperature": 29.4,
                                "relative_humidity": 76.0,
                                "wind_speed": 3.1,
                                "cloud_area_fraction": 45.0,
                            }
                        },
                        "next_1_hours": {
                            "summary": {"symbol_code": "partlycloudy_day"},
                            "details": {"precipitation_amount": 0.0},
                        },
                    },
                },
                {
                    "time": "2026-12-07T04:00:00Z",
                    "data": {
                        "instant": {"details": {"air_temperature": 26.8}},
                        "next_6_hours": {
                            "summary": {"symbol_code": "lightrain"},
                            "details": {"precipitation_amount": 1.4},
                        },
                    },
                },
            ]
        },
    }


def test_openweather_401_falls_back_to_open_meteo_then_met_no(monkeypatch):
    calls = []

    def handler(request):
        calls.append((request.url.host, request.url.path))
        if request.url.host == "api.openweathermap.org":
            return httpx.Response(401, json={"message": "Invalid API key."})
        if request.url.host == "api.open-meteo.com":
            return httpx.Response(429, json={"reason": "rate limit"})
        if request.url.host == "api.met.no":
            return httpx.Response(200, json=_sample_met_no_payload())
        raise AssertionError(f"Unexpected host {request.url.host}")

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    service = WeatherService(None, Settings(_env_file=None, openweather_api_key="bad-key"))

    cur = asyncio.run(service.current_weather(lat=7.0731, lng=125.6128))
    assert cur.provider == "met-no"
    assert cur.temp_c == 29.4
    assert calls == [
        ("api.openweathermap.org", "/data/2.5/weather"),
        ("api.open-meteo.com", "/v1/forecast"),
        ("api.met.no", "/weatherapi/locationforecast/2.0/compact"),
    ]


def test_open_meteo_429_falls_back_to_met_no(monkeypatch):
    calls = []

    def handler(request):
        calls.append(request.url.host)
        if request.url.host == "api.open-meteo.com":
            return httpx.Response(429, json={"reason": "rate limit"})
        return httpx.Response(200, json=_sample_met_no_payload())

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    service = WeatherService(None, Settings(_env_file=None, openweather_api_key=None))

    fc = asyncio.run(service.forecast(lat=7.0731, lng=125.6128, days=2))
    assert fc.provider == "met-no"
    assert fc.current is not None and fc.current.provider == "met-no"
    assert len(fc.days) == 2
    assert fc.days[1].condition.main == "Rain"
    # MET Norway gives no rain probability; none is guessed from the symbol.
    assert all(day.rain_chance_percent is None for day in fc.days)
    assert calls == ["api.open-meteo.com", "api.met.no"]


def test_stale_cache_served_when_free_providers_fail(monkeypatch):
    fail_all = False

    def handler(request):
        if fail_all:
            return httpx.Response(429, json={"reason": "rate limit"})
        if request.url.host == "api.open-meteo.com":
            return httpx.Response(429, json={"reason": "rate limit"})
        return httpx.Response(200, json=_sample_met_no_payload())

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        "app.features.weather.service.httpx.AsyncClient",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    service = WeatherService(
        None,
        Settings(_env_file=None, openweather_api_key=None, openweather_current_cache_seconds=0),
    )

    first = asyncio.run(service.forecast(lat=7.0731, lng=125.6128, days=2))
    assert first.provider == "met-no"

    fail_all = True
    second = asyncio.run(service.forecast(lat=7.071, lng=125.611, days=2))
    assert second.provider == "met-no"
    # Saved weather says it is saved, and keeps only days that have not passed.
    assert first.is_stale is False
    assert second.is_stale is True
    assert second.current is not None and second.current.is_stale is True
    today = datetime.now(timezone(timedelta(hours=8))).date()
    assert [d.date for d in second.days] == [d.date for d in first.days if d.date >= today]


def test_open_meteo_day_without_probability_has_no_rain_chance():
    from app.features.weather.service import (
        _open_meteo_current_response,
        _open_meteo_forecast_response,
    )

    payload = {
        "latitude": 7.07,
        "longitude": 125.61,
        "current": {"time": "2026-12-07T08:00", "temperature_2m": 30.0, "weather_code": 2},
        "daily": {
            "time": ["2026-12-07", "2026-12-08"],
            "weather_code": [2, 61],
            "temperature_2m_max": [32.0, 29.5],
            "temperature_2m_min": [25.0, 24.0],
            "precipitation_probability_max": [None, 40],
        },
    }
    current = _open_meteo_current_response(payload, fallback_lat=7.07, fallback_lng=125.61)
    fc = _open_meteo_forecast_response(
        payload, fallback_lat=7.07, fallback_lng=125.61, days=2, current=current
    )
    assert fc.days[0].rain_chance_percent is None
    assert fc.days[1].rain_chance_percent == 40


def test_mark_stale_flags_both_parts_and_drops_past_days():
    from datetime import date

    from app.features.weather.schemas import (
        CurrentWeatherResponse,
        WeatherCondition,
        WeatherForecastDay,
        WeatherForecastResponse,
    )
    from app.features.weather.service import _mark_stale

    cond = WeatherCondition(main="Clouds", description="partly cloudy")
    current = CurrentWeatherResponse(lat=7.0, lng=125.6, condition=cond, advisory="ok")
    fc = WeatherForecastResponse(
        lat=7.0,
        lng=125.6,
        current=current,
        days=[
            WeatherForecastDay(date=date(2026, 12, d), condition=cond, advisory="ok")
            for d in (5, 6, 7, 8)
        ],
    )
    cur2, fc2 = _mark_stale(current, fc, today=date(2026, 12, 7))
    assert cur2.is_stale and fc2.is_stale and fc2.current.is_stale
    assert [d.date.day for d in fc2.days] == [7, 8]
    assert current.is_stale is False  # the inputs are not changed
