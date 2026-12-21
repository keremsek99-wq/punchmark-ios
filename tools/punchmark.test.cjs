'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// Run the actual demo in memory. No browser, network or downloaded files.
const html = fs.readFileSync(path.join(__dirname, '../preview/PunchMark.html'), 'utf8');
const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)];
const art = scripts.find(match => match[1].includes('id="art"'))[2];
const boot = new Function(
  'document', 'window', 'localStorage', 'confirm', 'setTimeout', 'clearTimeout',
  scripts.at(-1)[2] + '\nreturn { rows, project, setMode, setTrade, trades, startWalk, edit, saveItem, reportDialog, asTable, punchSheet, csvCell, printHTML };'
);

function app(memory = new Map()) {
  const nodes = { art: { textContent: art } };
  const get = key => nodes[key] ??= {
    value: '', addEventListener() {}, scrollIntoView() {}, focus() {},
    showModal() { this.open = true; }, close() { this.open = false; },
    getContext() { return {}; }
  };
  const document = { getElementById: get, body: { classList: { toggle() {} } } };
  const window = { addEventListener() {}, scrollTo() {} };
  const storage = { getItem: k => memory.get(k), setItem: (k, v) => memory.set(k, v) };
  const api = boot(document, window, storage, () => true, () => {}, () => {});
  return { ...api, get };
}

test('Overdue, active, closed and trade filters use the same project', () => {
  const a = app();
  const numbers = scope => a.rows(scope).map(r => r.n);
  assert.deepEqual(numbers('active'), [2, 1]);
  assert.deepEqual(numbers('late'), [2]);
  assert.deepEqual(numbers('closed'), [3]);
  const trade = a.rows('closed')[0].trade;
  a.setTrade(a.trades().indexOf(trade) + 1);
  assert.deepEqual(numbers('all'), [3]);
  assert.deepEqual(numbers('active'), []);
  a.setMode('active');
  assert.equal(a.get('reportBtn').disabled, true);
});

test('A new walk keeps existing entries and persists only valid additions', () => {
  const memory = new Map();
  const a = app(memory);
  a.startWalk();
  assert.equal(a.rows('walk').length, 0);
  a.edit();
  a.get('title').value = 'Tile gap';
  a.saveItem(false);
  assert.equal(a.rows('all').length, 3);
  assert.ok(a.get('warning').textContent);
  a.get('room').value = 'Lobby';
  a.get('status').value = '0';
  a.get('priority').value = '1';
  a.saveItem(false);
  const restored = app(memory);
  assert.equal(restored.rows('all').length, 4);
  assert.deepEqual(restored.rows('walk').map(r => [r.n, r.title, r.room]), [[4, 'Tile gap', 'Lobby']]);
});

test('A filtered report keeps both photos and excludes other entries from print and Excel', () => {
  const a = app();
  const omitted = a.rows('active').map(r => r.title);
  a.setMode('closed');
  a.reportDialog();
  const rows = a.asTable();
  assert.equal(rows.length, 1);
  assert.equal(rows[0].n, 3);
  assert.match(rows[0].before, /^data:image\/jpeg;base64,/);
  assert.match(rows[0].after, /^data:image\/jpeg;base64,/);
  const print = a.printHTML(a.project(), 'QA <1>', '');
  assert.ok(print.includes('QA &lt;1&gt;'));
  const workbook = Buffer.from(a.punchSheet(a.project(), rows, 'Closed'));
  assert.equal(workbook.readUInt32LE(0), 0x04034b50);
  assert.equal(workbook.readUInt32LE(workbook.length - 22), 0x06054b50);
  // The preview stores uncompressed XML in its workbook ZIP.
  assert.ok(workbook.includes('xl/worksheets/sheet1.xml'));
  assert.ok(workbook.includes('xl/media/'));
  for (const output of [print, workbook]) {
    assert.ok(output.includes(rows[0].title));
    for (const title of omitted) assert.ok(!output.includes(title));
  }
});

test('CSV quotes separators, embedded quotes and formula-like text', () => {
  const { csvCell } = app();
  assert.equal(csvCell('A;"B"'), '"A;""B"""');
  for (const value of ['=1+1', '  +1', '-2', '@3']) {
    assert.equal(csvCell(value), '"' + "'" + value + '"');
  }
});
