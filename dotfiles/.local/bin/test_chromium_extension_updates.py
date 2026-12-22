import json
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path


def load_script():
    loader = SourceFileLoader("chromium_extension_updates", str(Path(__file__).parent / "chromium-extension-updates"))
    module = module_from_spec(spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


updates = load_script()

STORE_URL = "https://clients2.google.com/service/update2/crx"


def make_extension(user_data_dir, profile, extension_id, version, update_url=STORE_URL, name="Example"):
    directory = user_data_dir / profile / "Extensions" / extension_id / f"{version}_0"
    directory.mkdir(parents=True)
    manifest = {"name": name, "version": version, "update_url": update_url}
    (directory / "manifest.json").write_text(json.dumps(manifest))


def make_browser(tmp_path):
    tmp_path.mkdir(parents=True, exist_ok=True)
    (tmp_path / "Last Version").write_text("159.0.1\n")
    make_extension(tmp_path, "Profile 1", "a" * 32, "1.0.0", name="Alpha")
    make_extension(tmp_path, "Profile 2", "a" * 32, "0.9.0", name="Alpha")
    make_extension(tmp_path, "Profile 1", "b" * 32, "2.0.0", name="Beta")
    make_extension(tmp_path, "Profile 1", "c" * 32, "3.0.0", update_url="https://example.org/updates.xml")
    return tmp_path


def response(entries):
    apps = "".join(
        f'<app appid="{id}"><updatecheck status="ok" version="{version}" codebase="https://dl/{id}.crx"/></app>'
        for id, version in entries.items()
    )
    return f'<gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">{apps}</gupdate>'


def test_only_store_extensions_are_listed(tmp_path):
    installed = updates.list_installed_extensions(make_browser(tmp_path))
    assert sorted({item["id"] for item in installed}) == ["a" * 32, "b" * 32]


def test_lowest_version_is_used_for_the_query(tmp_path):
    installed = updates.list_installed_extensions(make_browser(tmp_path))
    assert updates.lowest_version_per_id(installed)["a" * 32] == "0.9.0"


def test_pending_lists_every_profile_that_is_behind(tmp_path):
    fetch = lambda url: response({"a" * 32: "1.0.0", "b" * 32: "2.0.0"})
    installed, pending = updates.collect_pending(make_browser(tmp_path), fetch)
    assert [(item["profile"], item["latest"]) for item in pending] == [("Profile 2", "1.0.0")]


def test_version_compare_is_numeric():
    assert updates.version_key("2026.11.10") > updates.version_key("2026.11.2")


def test_check_notifies_once_for_the_same_pending_list(tmp_path):
    browser = make_browser(tmp_path / "browser")
    state = tmp_path / "state"
    fetch = lambda url: response({"a" * 32: "1.1.0"})
    sent = []
    updates.run_check(browser, state, fetch, notifier=sent.append, done_notifier=sent.append)
    updates.run_check(browser, state, fetch, notifier=sent.append, done_notifier=sent.append)
    assert len(sent) == 1


def test_stage_writes_external_extension_and_records_it(tmp_path):
    browser = make_browser(tmp_path / "browser")
    state = tmp_path / "state"
    fetch = lambda url: response({"a" * 32: "1.1.0"})
    downloaded = []
    updates.run_stage(browser, state, ["a" * 32], fetch, download=lambda url, path: downloaded.append(url))
    description = json.loads((browser / "External Extensions" / f"{'a' * 32}.json").read_text())
    assert description["external_version"] == "1.1.0"
    assert downloaded == [f"https://dl/{'a' * 32}.crx"]
    assert updates.read_staged(state)["a" * 32]["version"] == "1.1.0"


def test_done_notification_when_staged_version_is_installed(tmp_path):
    browser = make_browser(tmp_path / "browser")
    state = tmp_path / "state"
    updates.write_staged(state, {"b" * 32: {"name": "Beta", "version": "2.0.0"}})
    done = []
    updates.run_check(browser, state, lambda url: response({}), notifier=lambda pending: None, done_notifier=done.append)
    assert done and updates.read_staged(state) == {}


def test_done_notification_waits_for_every_profile(tmp_path):
    browser = make_browser(tmp_path / "browser")
    state = tmp_path / "state"
    updates.write_staged(state, {"a" * 32: {"name": "Alpha", "version": "1.1.0"}})
    done = []
    updates.run_check(browser, state, lambda url: response({}), notifier=lambda pending: None, done_notifier=done.append)
    assert not done
