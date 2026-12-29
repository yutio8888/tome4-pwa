'use strict';
const assert = require('node:assert/strict');
const test = require('node:test');
const {protectionStatus, AutoBackup} = require('../recovery.js');

test('storage inspection never prompts and a rejected request is not persistence', async () => {
  let prompts = 0;
  const storage = {persisted:async () => false, persist:async () => { prompts++; return false; }};
  assert.equal(await protectionStatus(storage), 'available');
  assert.equal(prompts, 0);
  assert.equal(await protectionStatus(storage, true), 'denied');
  assert.equal(prompts, 1);
  storage.persist = async () => true;
  assert.equal(await protectionStatus(storage, true), 'protected');
  assert.equal(await protectionStatus({persisted:async () => true}), 'protected');
  assert.equal(await protectionStatus(undefined), 'unsupported');
  assert.equal(await protectionStatus({persisted:async () => false}), 'unsupported');
  storage.persist = async () => { throw new Error('Private storage unavailable'); };
  assert.equal(await protectionStatus(storage, true), 'unsupported');
  assert.equal(await protectionStatus({persisted:storage.persist}), 'unsupported');
});

test('only complete character writes are copied, with at most one copy in flight', async t => {
  const requests = [], saved = [];
  global.Characters = {
    list:() => ['one', 'two'],
    pack:fs => new Promise(resolve => { requests.push(() => resolve(fs)); })
  };
  t.after(() => { delete global.Characters; });
  const store = {put:async (...args) => saved.push(args)};
  const auto = new AutoBackup(store, () => {});
  const state = {lastSave:null};
  await auto.observe(state, 'profile');
  state.lastSave = new Date(10);
  for (const key of ['failure','aborted','pending']) await auto.observe({...state,[key]:true}, 'partial');
  assert.equal(requests.length, 0);
  const first = auto.observe(state, 'one');
  await auto.observe(state, 'duplicate');
  state.lastSave = new Date(11);
  await auto.observe(state, 'two');
  state.lastSave = new Date(12);
  await auto.observe(state, 'three');
  assert.equal(requests.length, 1);
  requests.shift()();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(requests.length, 1);
  requests.shift()();
  await first;
  assert.deepEqual(saved.map(([,date,count]) => [date,count]), [[10,2],[12,2]]);
  await auto.observe(state, 'already done');
  assert.equal(requests.length, 0);
  assert.equal(auto.busy, false);
});

test('quota failure does not change primary status and the next save attempts a new copy', async t => {
  const warn = console.warn;
  console.warn = () => {};
  global.Characters = {list:() => ['one'], pack:async () => new Blob(['file'])};
  t.after(() => { delete global.Characters; console.warn = warn; });
  let writes = 0;
  const store = {put:async () => { if (++writes === 1) throw new DOMException('Full', 'QuotaExceededError'); }};
  const auto = new AutoBackup(store, () => {});
  const original = new Date();
  const state = {lastSave:original};
  await auto.observe(state, null);
  assert.deepEqual(state,{lastSave:original});
  assert.match(auto.error,/未完成/);
  await auto.observe(state, null);
  assert.equal(writes, 1);
  state.lastSave = new Date();
  await auto.observe(state, null);
  assert.equal(writes, 2);
  assert.equal(auto.error, '');
});
