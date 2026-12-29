'use strict';
const assert = require('node:assert/strict');
const test = require('node:test');
const {LocalSaves} = require('../storage.js');

function store() {
  const queue = [];
  const saves = new LocalSaves(() => {});
  saves.sync = (populate, done) => {
    assert.equal(populate, false);
    assert.equal(queue.length, 0, 'overlapping IndexedDB transactions');
    queue.push(done);
  };
  return {saves, queue};
}

test('temporary files cannot be flushed mid-save', () => {
  const {saves, queue} = store();
  saves.gameState(true, true);
  saves.changed();
  saves.flush(); // e.g. switch tabs
  assert.equal(queue.length, 0);
  saves.gameState(true, false); // world
  saves.gameState(false, false);
  assert.equal(saves.pending, true);
  assert.equal(saves.lastSave, null);
  assert.equal(saves.writingCharacter, true);
  queue.shift()();
  assert.equal(saves.pending, false);
  assert.ok(saves.lastSave instanceof Date);
});

test('a profile sync during play cannot be reported as a character save', () => {
  const {saves, queue} = store();
  saves.changed();
  saves.flush();
  saves.gameState(true, true);
  saves.changed();
  queue.shift()();
  assert.equal(queue.length, 0);
  assert.ok(saves.pending);
  assert.equal(saves.lastSave, null);
  saves.gameState(false, false);
  saves.changed();
  saves.flush();
  queue.shift()();
  assert.ok(saves.lastSave);
  assert.ok(saves.pending);
  queue.shift()();
  assert.equal(saves.pending, false);
});

test('failed sync retains the unsaved character and permits an explicit retry', () => {
  const {saves, queue} = store();
  const error = new Error('storage full');
  saves.gameState(true, true);
  saves.gameState(false, false);
  const report = console.error;
  try {
    console.error = () => {};
    queue.shift()(error);
  } finally {
    console.error = report;
  }
  assert.equal(saves.lastSave, null);
  assert.equal(saves.failure, error);
  assert.ok(saves.pending);
  saves.flush();
  queue.shift()();
  assert.ok(saves.lastSave);
  assert.equal(saves.failure, null);
  assert.equal(saves.pending, false);
});

test('a rejected archive cannot reach storage after a late sync or visibility change', () => {
  const {saves, queue} = store();
  saves.changed();
  saves.flush();
  saves.gameState(true, true);
  saves.changed();
  saves.abort();
  queue.shift()();
  saves.changed();
  saves.gameState(false, false);
  saves.flush();
  assert.equal(queue.length, 0);
  assert.equal(saves.pending, false);
  assert.equal(saves.lastSave, null);
});

test('a save starting during the remote index read defers the old transaction', () => {
  const {saves, queue} = store();
  let transactions = 0;
  const idb = {reconcile(src, dst, done) { transactions++; done(); }};
  saves.guardWrites(idb);
  saves.gameState(true, true);
  saves.gameState(false, false);
  saves.gameState(true, false);
  idb.reconcile({type:'local'}, {}, queue.shift());
  assert.equal(transactions, 0);
  assert.equal(saves.lastSave, null);
  assert.equal(saves.failure, null);
  assert.equal(queue.length, 0);
  saves.gameState(false, false);
  idb.reconcile({type:'local'}, {}, queue.shift());
  assert.equal(transactions, 1);
  assert.ok(saves.lastSave instanceof Date);
  assert.equal(saves.pending, false);
});
