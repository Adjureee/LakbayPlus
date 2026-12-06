from datetime import date, datetime

from pydantic import BaseModel, Field


class WeatherCondition(BaseModel):
    code: int | None = None
    main: str
    description: str
    icon: str | None = None


class CurrentWeatherResponse(BaseModel):
    provider: str = "openweather"
    location_name: str | None = None
    lat: float
    lng: float
    observed_at: datetime | None = None
    temp_c: float | None = None
    feels_like_c: float | None = None
    temp_min_c: float | None = None
    temp_max_c: float | None = None
    humidity_percent: int | None = None
    wind_speed_mps: float | None = None
    clouds_percent: int | None = None
    rain_1h_mm: float | None = None
    condition: WeatherCondition
    advisory: str
    # True when every provider failed and this is the last weather we saved for
    # the place: it may be hours or days old, so the app must say so.
    is_stale: bool = False


class WeatherForecastDay(BaseModel):
    date: date
    temp_min_c: float | None = None
    temp_max_c: float | None = None
    temp_avg_c: float | None = None
    # None when the provider gives no rain probability; never estimated.
    rain_chance_percent: int | None = Field(default=None, ge=0, le=100)
    condition: WeatherCondition
    advisory: str


class WeatherForecastResponse(BaseModel):
    provider: str = "openweather"
    location_name: str | None = None
    lat: float
    lng: float
    days: list[WeatherForecastDay]
    current: CurrentWeatherResponse | None = None
    is_stale: bool = False
