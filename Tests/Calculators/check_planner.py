"""Use a local copy of the public feeding calculator (index.html, app.js, foods.js).
Run python3 Tests/Calculators/check_planner.py PATH_TO_DIRECTORY with Playwright.
All HTTP requests are intercepted. No accounts or live services are used.
"""
import json
import os
from pathlib import Path
import sys
from urllib.parse import urlparse

from playwright.sync_api import Error, sync_playwright

root = Path(__file__).resolve().parents[2]
source = (root / 'KareySharey/Feeding/PlannerImport.swift').read_text()
folder = Path(sys.argv[1])
files = {'/': 'index.html', '/app.js': 'app.js', '/foods.js': 'foods.js'}


def script(name):
    return source.split(f'static let {name} = #"""')[1].split('"""#')[0]


def local_only(route):
    path = urlparse(route.request.url).path
    if path in files:
        route.fulfill(path=folder / files[path])
    else:
        route.abort()


def check(browser, locale):
    page = browser.new_page(locale=locale)
    page.route("**/*", local_only)
    page.add_init_script(script("watchEdits"))
    page.goto('https://planner.invalid/')
    page.wait_for_selector('#foodRows .food-card', timeout=4000)

    def read(name):
        return json.loads(page.evaluate("() => {" + script(name) + "}"))

    def apply(value):
        return page.evaluate("(target) => {" + script('setTarget') + "}", value)

    assert not any(read('readProfile').values()), "Example profile leaked into guide"
    page.fill('#weight', '12')
    page.fill('#age', '0.2')
    page.fill('#breed', 'Example')
    profile = read('readProfile')
    assert abs(profile['weightKG'] - 12 * 0.45359237) < 1e-6
    assert profile['ageYears'] == 0.2 and profile['breed'] == 'Example'
    assert not profile['status']
    assert not apply(10) and not apply(10001) and apply(2800)
    page.locator('#foodRows .food-card [data-share="50"]').first.click()
    page.locator('#foodRows .food-card [data-share="50"]').last.click()
    menu = read('readMenu')
    assert set(menu) == {'foods', 'extrasKcal', 'targetKcal'}
    assert menu['targetKcal'] == 2800 and menu['extrasKcal'] > 0
    assert len(menu['foods']) == 2
    assert abs(sum(f['kcal'] for f in menu['foods']) + menu['extrasKcal'] - 2800) <= 0.11
    assert menu['foods'][0]['gramsPerCup'] and menu['foods'][1]['gramsPerCup'] is None
    page.locator('#foodRows .food-card').first.evaluate('e => e.remove()')
    try:
        read('readMenu')
        raise AssertionError("Partial food table was accepted")
    except Error as error:
        assert 'Incomplete food table' in str(error)
    page.close()
    print(locale, "passed edited profile, calorie target, food, density, extras and incomplete table checks")


with sync_playwright() as runtime:
    chromium = runtime.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH'))
    for locale in ['en-US', 'de-DE', 'ar-EG']:
        check(chromium, locale)
    chromium.close()
