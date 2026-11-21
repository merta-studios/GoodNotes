"""V34 regression: type-check hot spot at the old NotebookView.swift:81.

Run together with the macOS iOS-SDK type-check workflow; this source check
alone cannot establish that Swift Playgrounds builds the app on iPad.
"""
from pathlib import Path

root = Path(__file__).resolve().parent.parent
assert (root / 'VERSION').read_text().strip() == '34'
source = (root / 'GoodNotesBetaV34.swiftpm/Sources/NotebookView.swift').read_text()

lasso = source.split('private var lassoItems: [UIView] {', 1)[1].split('private var lassoAdvancedItems:', 1)[0]
assert 'var items: [UIView] = []' in lasso
for field in ('lassoFilterHeading', 'lassoFilterLabel', 'lassoFilterSwitch',
              'lassoFilterHoverRow', 'lassoFilterIcon', 'lassoAdvancedButton'):
    assert f'items.append({field})' in lasso
for field in ('lassoModeChoices', 'extraLassoLabels', 'extraLassoIcons',
              'extraLassoSwitches', 'extraLassoRows'):
    assert f'in {field} {{ items.append(' in lasso
assert ' + [' not in lasso and ' + extra' not in lasso

settings = source.split('private var settingsItems: [UIView] {', 1)[1].split('private var openPopover:', 1)[0]
assert 'var items: [UIView] = [' in settings
for field in ('extraEraserLabels', 'extraEraserIcons',
              'extraEraserSwitches', 'extraEraserRows'):
    assert f'in {field} {{ items.append(' in settings
assert ' + extra' not in settings
assert (root / '.github/workflows/ios-typecheck.yml').is_file()
print('OK: V34 typed popover arrays and macOS iOS-SDK type-check workflow')
