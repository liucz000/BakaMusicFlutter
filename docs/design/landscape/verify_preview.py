"""Design-only browser checks. Requires playwright and an installed Chromium.

python verify_preview.py --browser-executable PATH_TO_CHROME
Outputs stay under the repository's ignored artifacts/ directory.
"""

import argparse
import json
import sys
from pathlib import Path


def main():
    root = Path(__file__).resolve().parents[3]
    sys.path.insert(0, str(root / "artifacts/landscape-preview-tools"))
    from playwright.sync_api import sync_playwright

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser-executable", required=True)
    args = parser.parse_args()
    output = root / "artifacts/landscape-preview"
    output.mkdir(parents=True, exist_ok=True)
    checks, errors = [], []

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(
            executable_path=args.browser_executable, headless=True
        )
        page = browser.new_page(viewport={"width": 1600, "height": 1150})
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
        page.on("requestfailed", lambda req: errors.append(req.url))
        page.goto(Path(__file__).with_name("index.html").as_uri())

        def check(value, name):
            assert value, name
            checks.append(name)

        def settle():
            page.wait_for_timeout(80)

        frame = page.locator("#app-window")
        check(frame.get_attribute("data-nav") == "rail", "default compact rail")
        check(page.locator("#track-list .track-row").count() == 30, "sample list rendered")
        page.locator("#query").fill("Landscape")
        page.locator("#query").press("Enter")
        check("Landscape" in page.locator("#results-label").inner_text(), "search submits")
        scroll = page.locator("#search-scroll")
        scroll.hover()
        page.mouse.wheel(0, 460)
        settle()
        before = scroll.evaluate("e => e.scrollTop")
        check(before > 0, "search accepts vertical wheel")
        page.locator("#rotate").click()
        settle()
        check(frame.get_attribute("data-nav") == "bottom", "portrait retains bottom navigation")
        check(page.locator("#query").input_value() == "Landscape", "query survives rotation")
        check(scroll.evaluate("e => e.scrollTop") > 0, "scroll survives rotation")
        page.locator("#rotate").click()
        page.locator("#ime-toggle").check()
        settle()
        check(frame.get_attribute("data-focus") == "true", "IME focus mode")
        check(not page.locator("#mini-player").is_visible(), "IME releases player space")
        check(scroll.evaluate("e => e.clientHeight") > 48, "IME leaves scroll viewport")
        page.locator(".search-toolbar [data-action=filters]").click()
        check(page.locator(".overlay-panel").is_visible(), "filter overlay opens")
        page.keyboard.press("Escape")
        check(not page.locator("#app-overlay").is_visible(), "Escape dismisses overlay")
        page.locator("#ime-toggle").uncheck()
        page.locator("#mini-player [data-action=queue]").click()
        page.locator("#overlay-body").hover()
        page.mouse.wheel(0, 1200)
        settle()
        check(page.locator("#overlay-body").evaluate("e => e.scrollTop") > 0, "queue scrolls independently")
        page.keyboard.press("Escape")
        page.locator("#mini-player [data-action=player]").click()
        check(frame.get_attribute("data-player") == "true", "player opens")
        page.locator(".primary-play").click()
        check(page.locator(".primary-play").get_attribute("aria-pressed") == "true", "play state responds")
        page.locator("[data-action=close-player]").click()
        page.locator("#rail-nav [data-page=settings]").click()
        check(page.locator(".setting-card").count() == 4, "all settings grouped")
        page.locator("[data-action=path]").click()
        page.locator("#demo-form-input").fill("retained draft")
        page.locator("#rotate").click()
        settle()
        check(page.locator("#demo-form-input").input_value() == "retained draft", "form draft survives rotation")
        page.keyboard.press("Escape")
        page.locator("#rotate").click()
        page.locator("#rail-nav [data-page=search]").click()
        for preset in ["568,320", "667,375", "844,390", "1024,600", "1280,800", "390,844"]:
            page.locator("#preset").select_option(preset)
            settle()
            check(frame.evaluate("e => e.scrollWidth <= e.clientWidth + 1"), f"window bounds {preset}")
            check(scroll.evaluate("e => e.clientHeight > 0"), f"scroll viewport {preset}")
        for variant, mode in [("bottom", "bottom"), ("rail", "rail"), ("expanded", "expanded")]:
            page.locator(f"[data-variant={variant}]").click()
            settle()
            check(frame.get_attribute("data-nav") == mode, f"variant {variant}")
        page.locator("[data-variant=rail]").click()
        for selector in ["#cutout-toggle", "#dark-toggle", "#large-toggle"]:
            page.locator(selector).check()
        settle()
        check(scroll.evaluate("e => e.scrollWidth <= e.clientWidth + 1"), "large type and cutouts stay bounded")
        frame.screenshot(path=str(output / "search-landscape.png"))
        page.set_viewport_size({"width": 390, "height": 844})
        settle()
        check(page.evaluate("document.documentElement.scrollWidth <= innerWidth"), "small browser controls stay in bounds")
        check(frame.evaluate("e => e.clientWidth") <= 390, "preview responds to its real width")
        check(not errors, f"clean console and resources: {errors}")
        report = {"browser": browser.version, "checks": checks, "count": len(checks), "errors": errors}
        (output / "verification.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
        print(json.dumps(report))
        browser.close()


if __name__ == "__main__":
    main()
