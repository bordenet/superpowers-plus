'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const router = require('../lib/skill-router');

test('ambient API credentials do not enable network access during skill discovery', async (t) => {
  const previous = process.env.OPENAI_API_KEY;
  t.after(() => {
    if (previous === undefined) delete process.env.OPENAI_API_KEY;
    else process.env.OPENAI_API_KEY = previous;
  });
  process.env.OPENAI_API_KEY = 'fixture-only';
  const send = t.mock.method(global, 'fetch', () => { throw new Error('unexpected request'); });
  assert.equal(router.getRouterInfo().default, 'tfidf');
  const skills = [{ name: 'example', description: 'read local evidence', triggers: ['evidence'] }];
  const result = await router.matchSkills('evidence', skills);
  assert.equal(result[0].name, 'example');
  assert.equal(send.mock.callCount(), 0);
});
