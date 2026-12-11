import fakeredis
import pytest
from redis.exceptions import ConnectionError
from types import SimpleNamespace

from app.core.exceptions import LakbayAPIError
from app.core.provider_usage import (
    ProviderCache,
    ProviderLimiter,
    RedisSlidingWindowLimiter,
    RedisTTLCache,
)


def test_two_clients_share_atomic_limit_and_cache():
    server = fakeredis.FakeServer()
    first = fakeredis.FakeRedis(server=server, decode_responses=True)
    second = fakeredis.FakeRedis(server=server, decode_responses=True)
    first_limiter = RedisSlidingWindowLimiter(first)
    second_limiter = RedisSlidingWindowLimiter(second)
    rules = [("groq:model:test", 1, 60, 1)]

    first_limiter.reserve_many(rules, code="limit", message="Busy")
    with pytest.raises(LakbayAPIError) as error:
        second_limiter.reserve_many(rules, code="limit", message="Busy")
    assert error.value.status_code == 429
    assert int(error.value.headers["Retry-After"]) >= 1

    RedisTTLCache(first).put("weather:location", {"temp": 25}, ttl_seconds=60)
    assert RedisTTLCache(second).get("weather:location") == {"temp": 25}


def test_rejected_multi_rule_does_not_consume_other_redis_allowance():
    client = fakeredis.FakeRedis(decode_responses=True)
    limiter = RedisSlidingWindowLimiter(client)
    limiter.reserve_many([("app", 1, 86400, 1)], code="limit", message="Busy")

    with pytest.raises(LakbayAPIError):
        limiter.reserve_many(
            [("user", 1, 86400, 1), ("app", 1, 86400, 1)],
            code="limit", message="Busy",
        )
    limiter.reserve_many([("user", 1, 86400, 1)], code="limit", message="Busy")


def test_redis_failure_fails_closed():
    class BrokenRedis:
        def eval(self, *args):
            raise ConnectionError("unavailable")

    with pytest.raises(LakbayAPIError) as error:
        RedisSlidingWindowLimiter(BrokenRedis()).reserve_many(
            [("app", 1, 60, 1)], code="limit", message="Busy",
        )
    assert error.value.status_code == 503
    assert error.value.code == "provider_usage_store_unavailable"


def test_configured_proxies_use_shared_redis(monkeypatch):
    import app.core.provider_usage as usage

    client = fakeredis.FakeRedis(decode_responses=True)
    monkeypatch.setattr(
        usage, "get_settings",
        lambda: SimpleNamespace(provider_usage_redis_url="redis://test"),
    )
    monkeypatch.setattr(usage, "_redis_client", lambda url: client)
    first = ProviderLimiter()
    second = ProviderLimiter()
    first.reserve("shared", limit=1, code="limit", message="Busy")
    with pytest.raises(LakbayAPIError):
        second.reserve("shared", limit=1, code="limit", message="Busy")

    ProviderCache().put("weather", {"ok": True}, ttl_seconds=60)
    assert ProviderCache().get("weather") == {"ok": True}


class _BrokenRedis:
    """A Redis that cannot be reached."""

    def eval(self, *args):
        raise ConnectionError("unavailable")

    def get(self, *args):
        raise ConnectionError("unavailable")

    def set(self, *args, **kwargs):
        raise ConnectionError("unavailable")


def _use_redis(monkeypatch, client) -> None:
    import app.core.provider_usage as usage

    monkeypatch.setattr(
        usage, "get_settings",
        lambda: SimpleNamespace(provider_usage_redis_url="redis://test"),
    )
    monkeypatch.setattr(usage, "_redis_client", lambda url: client)


def test_an_unreachable_redis_falls_back_to_local_counters(monkeypatch, caplog):
    """A Redis outage must not take AI chat down: this worker counts on its own."""
    _use_redis(monkeypatch, _BrokenRedis())
    limiter = ProviderLimiter()

    limiter.reserve("guest", limit=1, code="limit", message="Busy")
    # The local count still holds the limit.
    with pytest.raises(LakbayAPIError) as error:
        limiter.reserve("guest", limit=1, code="limit", message="Busy")
    assert error.value.status_code == 429
    assert "provider usage store unavailable" in caplog.text

    cache = ProviderCache()
    cache.put("weather", {"ok": True}, ttl_seconds=60)
    assert cache.get("weather") == {"ok": True}


def test_a_working_redis_is_used_instead_of_local_counters(monkeypatch):
    client = fakeredis.FakeRedis(decode_responses=True)
    _use_redis(monkeypatch, client)
    limiter = ProviderLimiter()

    limiter.reserve("guest", limit=5, code="limit", message="Busy")

    assert any("guest" in key for key in client.keys("*"))
    assert limiter.local._requests == {}


def test_per_user_limiter_and_osm_cache_share_redis_across_workers(monkeypatch):
    from app.features.geo_analytics.dependencies import GeoGroupLimiter
    from app.features.planning.dependencies import PlanningRouteLimiter
    from app.integrations.osm.client import _cache as osm_cache

    server = fakeredis.FakeServer()
    worker_a = fakeredis.FakeRedis(server=server, decode_responses=True)
    worker_b = fakeredis.FakeRedis(server=server, decode_responses=True)

    _use_redis(monkeypatch, worker_a)
    GeoGroupLimiter(limit=1).check(user_id=42)
    PlanningRouteLimiter(limit=1).check(user_id=42)
    osm_cache.put("osm:q1", [{"type": "node", "id": 1}], ttl_seconds=60)

    _use_redis(monkeypatch, worker_b)
    with pytest.raises(LakbayAPIError) as geo_err:
        GeoGroupLimiter(limit=1).check(user_id=42)
    assert geo_err.value.code == "geo_group_rate_limit_exceeded"

    with pytest.raises(LakbayAPIError) as route_err:
        PlanningRouteLimiter(limit=1).check(user_id=42)
    assert route_err.value.code == "planning_route_rate_limit_exceeded"

    assert osm_cache.get("osm:q1") == [{"type": "node", "id": 1}]
