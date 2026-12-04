import asyncio

import httpx
import pytest

from app.core.config import Settings
from app.core.exceptions import LakbayAPIError
from app.features.weather.service import WeatherService, _weather_cache, _weather_limiter


@pytest.fixture(autouse=True)
def clear_weather_guards():
    _weather_cache.clear()
    _weather_limiter.clear()
    yield
    _weather_cache.clear()
    _weather_limiter.clear()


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
