import test from 'node:test';
import assert from 'node:assert/strict';
import {
  THEME_MODES,
  THEME_LABELS,
  DARK_PALETTES,
  DARK_PALETTE_IDS,
  DEFAULT_DARK_PALETTE,
  normalizeDarkPalette,
  getDarkPaletteMeta,
} from '../src/core/theme.js';

test('主题模式与标签完整', () => {
  assert.deepEqual(THEME_MODES, ['system', 'light', 'dark']);
  assert.deepEqual(Object.keys(THEME_LABELS), ['system', 'light', 'dark']);
});

test('深色配色包含全部内置方案且 id 唯一', () => {
  assert.deepEqual(DARK_PALETTE_IDS, [
    'dark-plus',
    'one-dark-pro',
    'tokyo-night',
    'tokyo-night-storm',
    'nord',
    'dark-islands',
  ]);
  assert.equal(new Set(DARK_PALETTE_IDS).size, DARK_PALETTES.length);
  assert.equal(DEFAULT_DARK_PALETTE, 'dark-plus');
});

test('每个深色配色都提供名称、说明与三色预览', () => {
  for (const palette of DARK_PALETTES) {
    assert.ok(palette.label.length > 0);
    assert.ok(palette.description.includes('#'));
    assert.equal(palette.colors.length, 3);
    for (const color of palette.colors) {
      assert.match(color, /^#[0-9a-f]{6}$/i);
    }
  }
});

test('normalizeDarkPalette 对非法值回退 Dark+', () => {
  assert.equal(normalizeDarkPalette('tokyo-night'), 'tokyo-night');
  assert.equal(normalizeDarkPalette('unknown'), 'dark-plus');
  assert.equal(normalizeDarkPalette(undefined), 'dark-plus');
  assert.equal(normalizeDarkPalette(null), 'dark-plus');
});

test('getDarkPaletteMeta 返回对应的配色元数据', () => {
  const nord = getDarkPaletteMeta('nord');
  assert.equal(nord.label, 'Nord');
  assert.equal(nord.colors[0], '#2e3440');
  assert.equal(getDarkPaletteMeta('missing').id, 'dark-plus');
});
