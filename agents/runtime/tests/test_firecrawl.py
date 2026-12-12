"""Private host renderer. Neither DNS, a webpage nor a paid API is contacted."""

from __future__ import annotations

import json

import httpx
import pytest

from chuk_agents_runtime import firecrawl
from chuk_agents_runtime.firecrawl import Firecrawl
from chuk_agents_runtime.prompt import BASE_INSTRUCTIONS, upgrade_research_instructions
from chuk_agents_runtime.registry import ToolRegistry
from chuk_agents_runtime.web_fetch import (
    UNTRUSTED_NOTICE,
    WEB_FETCH_SCHEMA,
    make_web_fetch_handler,
    register_web_fetch,
)

URL = "https://public.test/page"
LOCAL = "http://127.0.0.1:13002/v2/scrape"
CLOUD = "https://api.firecrawl.dev/v2/scrape"
TOKEN = "a" * 64
KEY = "fc-" + "z" * 40
SHELL = '<html><body><div id="root"></div><script src="/app.js"></script></body></html>'


@pytest.fixture
def config(monkeypatch, tmp_path):
    monkeypatch.setattr(firecrawl, "_LIMITS", {})
    monkeypatch.setenv("AGENTS_FIRECRAWL_DIR", str(tmp_path))
    monkeypatch.delenv("AGENTS_FIRECRAWL_PORT", raising=False)
    token = tmp_path / "token"
    token.write_text(TOKEN + "\n")
    token.chmod(0o600)
    return tmp_path


def _enable_cloud(config, url=URL):
    cloud = config / "cloud.toml"
    cloud.write_text(f'api_key = "{KEY}"\nallow_urls = ["{url}"]\n')
    cloud.chmod(0o600)


def _schema():
    registry = ToolRegistry()
    register_web_fetch(registry)
    return registry.openai_tool("web_fetch")["function"]["parameters"]["properties"]


def _page(**meta):
    return httpx.Response(
        200,
        json={
            "success": True,
            "data": {
                "markdown": "# Rendered content",
                "metadata": {
                    "title": "Title",
                    "statusCode": 200,
                    "contentType": "text/html",
                    **meta,
                },
            },
        },
    )


def _fetch(requests, *, html=SHELL, status=200, mime="text/html", service=None, **options):
    def direct(request):
        assert request.method == "GET"
        assert "authorization" not in request.headers
        return httpx.Response(status, text=html, headers={"Content-Type": mime})

    def render(request):
        requests.append(request)
        return service(request) if service else _page()

    return make_web_fetch_handler(
        http_client=httpx.Client(transport=httpx.MockTransport(direct)),
        resolve=lambda host, port: ["127.0.0.1" if host == "private.test" else "93.184.216.34"],
        render_transport=httpx.MockTransport(render),
        **options,
    )


def test_host_configuration_is_private_optional_and_not_in_the_schema(config, monkeypatch):
    assert "render" in _schema()
    assert TOKEN not in repr(_schema()) + repr(Firecrawl.from_env())
    assert "render" not in WEB_FETCH_SCHEMA["properties"]
    (config / "token").chmod(0o644)
    assert "render" not in _schema()
    (config / "token").chmod(0o600)
    monkeypatch.setenv("AGENTS_FIRECRAWL_PORT", "https://other.test")
    assert Firecrawl.from_env() is None
    monkeypatch.delenv("AGENTS_FIRECRAWL_DIR")
    assert "render" not in _schema()
    requests = []
    fetch = _fetch(requests)
    assert fetch(URL)["ok"] and not fetch(URL, render=True)["ok"]
    assert not requests


def test_automatic_js_shell_renders_locally_with_only_target_and_scoped_token(config):
    requests = []
    result = _fetch(requests)(URL, max_chars=8)
    assert result["renderer"] == "firecrawl-local"
    assert result["content"] == "# Render" and result["truncated"]
    assert result["title"] == "Title"
    assert next(iter(result)) == "notice" and result["notice"] == UNTRUSTED_NOTICE
    assert len(requests) == 1
    request = requests[0]
    assert request.method == "POST" and str(request.url) == LOCAL
    assert request.headers["authorization"] == "Bearer " + TOKEN
    assert json.loads(request.content) == {
        "url": URL,
        "formats": ["markdown"],
        "onlyMainContent": True,
        "timeout": 30000,
    }
    assert TOKEN not in repr(result)


def test_explicit_render_and_redirect_keep_the_web_fetch_contract(config):
    requests = []
    fetch = _fetch(
        requests,
        html="<p>Article</p><script>1</script>",
        service=lambda _: _page(url="https://another.test/final"),
    )
    assert fetch(URL)["content"] == "Article"
    assert not requests
    result = fetch(URL, render=True)
    assert result["content"] == "# Rendered content"
    assert result["url"] == "https://another.test/final"
    assert result["redirects"] == [result["url"]]
    assert result["cross_origin_redirect"] == {
        "from": "https://public.test:443",
        "to": "https://another.test:443",
    }


def test_render_cannot_target_private_addresses_or_return_an_unsafe_redirect(config):
    requests = []
    fetch = _fetch(requests, service=lambda _: _page(url="https://private.test/"))
    for url in ["https://private.test/", "file:///etc/hosts", "https://user:pw@public.test/"]:
        assert not fetch(url, render=True)["ok"]
    assert not requests
    result = fetch(URL, render=True)
    assert not result["ok"] and "private.test" not in repr(result)
    assert len(requests) == 1


def test_busy_renderer_does_not_spend_credits_or_retry(config):
    _enable_cloud(config)
    requests = []
    with firecrawl._SLOTS, firecrawl._SLOTS:
        result = _fetch(requests)(URL, render=True)
    assert not result["ok"] and "busy" in result["error"]
    assert not requests


def test_direct_rate_limit_also_pauses_automatic_rendering(config):
    requests = []
    assert _fetch(requests, status=429)(URL)["status"] == 429
    assert _fetch(requests)(URL)["status"] == 429
    assert not requests


@pytest.mark.parametrize("status", [401, 403, 404, 429, 451, 500, 503])
def test_direct_refusals_do_not_trigger_renderer_or_cloud(config, status):
    _enable_cloud(config)
    requests = []
    fetch = _fetch(requests, status=status)
    assert fetch(URL, render=True)["status"] == status
    assert fetch(URL)["status"] == status
    assert not requests


def test_no_render_for_raw_api_or_challenge_pages(config):
    requests = []
    fetch = _fetch(requests)
    assert fetch(URL, render=False)["ok"]
    assert fetch(URL, grep="root")["ok"]
    assert fetch(URL, extract="images")["ok"]
    assert not fetch(URL, render=True, fields=["x"])["ok"]
    assert _fetch(requests, html='{"ok":1}', mime="application/json")(URL)["ok"]
    assert not _fetch(requests, html="<p>Access Denied</p>")(URL, render=True)["ok"]
    assert not requests


@pytest.mark.parametrize("status", [401, 403, 429, 500, 503])
@pytest.mark.parametrize("service_status", [True, False])
def test_no_paid_retry_of_renderer_http_or_page_errors(config, status, service_status):
    _enable_cloud(config)
    requests = []
    response = (
        httpx.Response(status, text="hidden secret") if service_status else _page(statusCode=status)
    )
    result = _fetch(requests, service=lambda _: response)(URL, render=True)
    assert not result["ok"] and "hidden secret" not in repr(result)
    assert [str(r.url) for r in requests] == [LOCAL]


def test_shared_rate_limit_stops_other_sidekicks_until_retry_after(config, monkeypatch):
    requests = []
    monkeypatch.setattr(firecrawl.time, "monotonic", lambda: 100.0)
    fetch = _fetch(requests, service=lambda _: httpx.Response(429, headers={"Retry-After": "90"}))
    assert not fetch(URL, render=True)["ok"]
    monkeypatch.setattr(firecrawl.time, "monotonic", lambda: 189.0)
    assert _fetch(requests)(URL, render=True)["status"] == 429
    assert len(requests) == 1
    monkeypatch.setattr(firecrawl.time, "monotonic", lambda: 191.0)
    assert _fetch(requests)(URL, render=True)["ok"]
    assert len(requests) == 2


def _offline(request):
    if str(request.url) == LOCAL:
        raise httpx.ConnectError("unavailable")
    return _page()


@pytest.mark.parametrize(
    "url", [URL, URL + "?session=sensitive", URL + "#fragment", "http://public.test/page"]
)
def test_cloud_disabled_and_restricted_to_explicit_queryless_https_urls(config, url):
    requests = []
    fetch = _fetch(requests, service=_offline)
    assert not fetch(url, render=True)["ok"]
    _enable_cloud(config, url)
    if url == URL:
        _enable_cloud(config, "https://public.test/other")
    assert not fetch(url, render=True)["ok"]
    assert [str(r.url) for r in requests] == [LOCAL, LOCAL]
    assert "#" not in json.loads(requests[0].content)["url"]


def test_cloud_only_on_local_connect_failure_with_separate_credentials(config):
    _enable_cloud(config)
    requests = []
    result = _fetch(requests, service=_offline)(URL, render=True)
    assert result["renderer"] == "firecrawl-cloud"
    assert [str(r.url) for r in requests] == [LOCAL, CLOUD]
    assert requests[0].headers["authorization"] == "Bearer " + TOKEN
    assert requests[1].headers["authorization"] == "Bearer " + KEY
    assert json.loads(requests[1].content)["storeInCache"] is False
    assert json.loads(requests[1].content)["proxy"] == "basic"
    assert KEY not in repr(result)


def test_unknown_outcome_bad_data_or_oversize_never_triggers_fallback(config):
    _enable_cloud(config)
    requests = []

    def timeout(_):
        raise httpx.ReadTimeout("not for the model")

    for service in (
        timeout,
        lambda _: httpx.Response(200, text="not JSON"),
        lambda _: httpx.Response(200, json={"success": True, "data": {"blocked": True}}),
        lambda _: httpx.Response(200, content=b"x" * 1000),
        lambda _: httpx.Response(302, headers={"location": "https://other.test/"}),
    ):
        result = _fetch(requests, service=service, max_bytes=500)(URL, render=True)
        assert not result["ok"] and "not for the model" not in repr(result)
    assert [str(r.url) for r in requests] == [LOCAL] * 5


def test_old_builtin_session_learns_render_without_modifying_custom_instructions():
    old = (
        "- Reserve `web_fetch` for known static text pages, documents or API responses.\n"
        "  It does not execute JavaScript or replace browser interaction. A 403, cookie\n"
        "  screen or empty extraction calls for the browser, not more raw search URLs.\n"
    )
    start = BASE_INSTRUCTIONS.index("- Use `web_fetch` for text")
    end = BASE_INSTRUCTIONS.index("- To show the user what the browser shows")
    stale = BASE_INSTRUCTIONS[:start] + old + BASE_INSTRUCTIONS[end:]
    assert upgrade_research_instructions(stale) == BASE_INSTRUCTIONS
    assert upgrade_research_instructions(old) == old
