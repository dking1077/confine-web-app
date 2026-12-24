import os
import redis
import json


redis_tab_cache = redis.Redis.from_url(
    os.getenv("REDIS_URL_TABS", "redis://redis:6379/6"),
    decode_responses=True
)


# workflow cache key, get, set, delete
def tab_key(user_id, tab_id):
    key = f"tabs:{user_id}:{tab_id}"
    return key


def tab_cache_get(key):
    cached = redis_tab_cache.get(key)
    if not cached:
        return None
    try:
        return json.loads(cached)
    except json.JSONDecodeError:
        return None


def tab_cache_set(key, value, ttl=43200):
    redis_tab_cache.setex(key, ttl, json.dumps(value))


def tab_cache_delete(key):
    redis_tab_cache.delete(key)

