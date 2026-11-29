from __future__ import annotations

import json
import time
from pathlib import Path

from playwright.sync_api import sync_playwright


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "submission" / "evidence"
OUT.mkdir(parents=True, exist_ok=True)


def wait_for_text(page, selector: str, expected: str) -> str:
    deadline = time.monotonic() + 60
    text = ""
    while time.monotonic() < deadline:
        text = page.locator(selector).inner_text().strip()
        if expected in text:
            return text
        page.wait_for_timeout(100)
    raise AssertionError(f"{selector} did not contain {expected!r}; got {text!r}")


with sync_playwright() as p:
    browser = p.chromium.launch(headless=True)
    page = browser.new_page(viewport={"width": 1440, "height": 1000}, device_scale_factor=1)
    console_errors: list[str] = []
    page_errors: list[str] = []
    page.on("console", lambda message: console_errors.append(message.text) if message.type == "error" else None)
    page.on("pageerror", lambda error: page_errors.append(str(error)))

    page.goto("http://127.0.0.1:8883", wait_until="networkidle")
    page.locator('[data-preset="h2"]').click()
    page.locator("#run").click()
    wait_for_text(page, "#status", "解析成功")
    assert page.locator("#metric-a").inner_text().strip() == "3"
    assert page.locator("#metric-b").inner_text().strip() == "1"
    page.locator('[data-tab="timeline"]').click()
    assert page.locator("#timeline .event").count() == 3
    page.locator("#nextFrame").click()
    assert page.locator("#probe-index").inner_text().strip() == "2/3"

    page.locator('[data-preset="hpack"]').click()
    page.locator("#run").click()
    wait_for_text(page, "#status", "解析成功")
    page.locator('[data-tab="dynamic"]').click()
    dynamic_text = page.locator("#dynamic").inner_text()
    assert "x-test" in dynamic_text and "one" in dynamic_text, dynamic_text

    page.screenshot(path=str(OUT / "protocol-xray-desktop.png"), full_page=True)
    page.set_viewport_size({"width": 390, "height": 844})
    page.wait_for_timeout(250)
    overflow = page.evaluate("document.documentElement.scrollWidth - window.innerWidth")
    assert overflow <= 1, f"mobile horizontal overflow: {overflow}"
    page.screenshot(path=str(OUT / "protocol-xray-mobile.png"), full_page=True)

    assert not console_errors, console_errors
    assert not page_errors, page_errors
    result = {
        "h2_frames": 3,
        "h2_streams": 1,
        "h2_timeline_events": 3,
        "h2_probe_after_step": "2/3",
        "hpack_dynamic_table": "x-test=one",
        "mobile_overflow_px": overflow,
        "console_errors": console_errors,
        "page_errors": page_errors,
        "screenshots": [
            "submission/evidence/protocol-xray-desktop.png",
            "submission/evidence/protocol-xray-mobile.png",
        ],
    }
    (OUT / "protocol-xray-browser.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(result, ensure_ascii=False, indent=2))
    browser.close()
