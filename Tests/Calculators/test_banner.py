"""Check the injected layout locally against a copy of the actual calculator.
Use python3 Tests/Calculators/test_banner.py PATH_TO_HTML with Playwright installed.
"""
import os
import sys
from pathlib import Path
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[2]
source = (root / 'KareySharey/Views/CalculatorsView.swift').read_text()
presentation = source.split('static let presentation = #"""')[1].split('"""#')[0]
html = Path(sys.argv[1]).read_text()


def check(browser, scheme):
    page = browser.new_page(viewport={'width': 375, 'height': 750},
                            color_scheme=scheme, is_mobile=True, has_touch=True)
    page.route('**/*', lambda route: route.abort())
    page.set_content(html, wait_until="domcontentloaded")
    page.evaluate(presentation)
    for _ in range(2):
        page.locator('[data-a=test-on]').click(timeout=3000)
        for w, h in [(320, 630), (390, 844), (430, 932), (844, 390)]:
            page.set_viewport_size(dict(width=w, height=h))
            page.evaluate('window.scrollTo(0,0)')
            page.wait_for_function("""() => {
                const bar = document.querySelector('#topbar');
                return bar.matches('.test.show') && bar.offsetHeight > 0 &&
                    bar.offsetHeight === parseFloat(getComputedStyle(document.documentElement)
                        .getPropertyValue('--bar'));
            }""", timeout=3000)
            banner = page.locator('#topbar')
            height = banner.bounding_box()['height']
            assert page.locator('h1').bounding_box()['y'] >= height, (scheme, w)
            assert page.locator('[data-a=test-off]').is_visible()
            page.evaluate('window.scrollTo(0,600)')
            assert abs(banner.bounding_box()['y']) < 1
            assert page.locator('.verdict').first.bounding_box()['y'] >= height - 1
        page.evaluate('window.scrollTo(0,0)')
        page.locator('#topbar [data-a=test-off]').click(timeout=2000)
        assert page.locator('#testinvite').is_visible()
        assert page.evaluate("document.documentElement.style.getPropertyValue('--bar')") == '0px'
    page.close()
    print(scheme, "passed at four sizes, including rotation and toggling twice")


with sync_playwright() as runtime:
    browser = runtime.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
    for scheme in ['light', 'dark']:
        check(browser, scheme)
    browser.close()
