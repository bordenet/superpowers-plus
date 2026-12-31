#!/usr/bin/env node
/**
 * CLI-level regression tests for `superpowers-cli.js use-skill`.
 *
 * Regression guard for the forceSpp/forceSpo scope bug (fixed in
 * hotfix/skill-router-forcespp-scope): `useSkill()` referenced the flags
 * as if they were in its own scope, but they were locals inside
 * `resolveSkillNamespace()`. Any unknown skill name crashed with
 * `Fatal: forceSpp is not defined` before the "not found" / "did you
 * mean" suggestion path could run — stalling agents mid-workflow.
 *
 * Run: node test/use-skill-cli.test.js
 */

'use strict';

const { spawnSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const CLI = path.resolve(__dirname, '..', 'superpowers-cli.js');

let pass = 0;
let fail = 0;

function run(args, extraEnv) {
  const env = Object.assign({}, process.env, extraEnv || {});
  const result = spawnSync('node', [CLI, ...args], {
    env,
    encoding: 'utf8',
    timeout: 20000,
  });
  return {
    code: result.status,
    stdout: result.stdout || '',
    stderr: result.stderr || '',
    combined: (result.stdout || '') + (result.stderr || ''),
  };
}

function assert(condition, msg) {
  if (condition) {
    pass++;
    console.log(`  ✅ ${msg}`);
  } else {
    fail++;
    console.log(`  ❌ ${msg}`);
  }
}

function assertContains(haystack, needle, msg) {
  assert(haystack.includes(needle), `${msg} (expected to contain: ${JSON.stringify(needle)})`);
}

function assertNotContains(haystack, needle, msg) {
  assert(!haystack.includes(needle), `${msg} (expected to NOT contain: ${JSON.stringify(needle)})`);
}

console.log('\n--- use-skill: unknown skill name (regression for forceSpp scope bug) ---');
{
  const r = run(['use-skill', 'zzz-nonexistent-skill-xyz']);
  assertNotContains(r.combined, 'forceSpp is not defined',
    'does NOT emit "forceSpp is not defined" on unknown skill');
  assertNotContains(r.combined, 'forceSpo is not defined',
    'does NOT emit "forceSpo is not defined" on unknown skill');
  assertContains(r.combined, 'not found',
    'emits a "not found" error on unknown skill');
  assert(r.code === 1, `exits non-zero on unknown skill (got: ${r.code}, want: 1)`);
}

console.log('\n--- use-skill: unknown spp: prefix (exercises forceSpp branch) ---');
{
  // SPP_SOURCE_DIR must be set for this path to reach the not-found branch
  // rather than the early "SPP_SOURCE_DIR not set" exit.
  const sppDir = process.env.SPP_SOURCE_DIR || path.resolve(__dirname, '..');
  const r = run(['use-skill', 'spp:zzz-nonexistent-skill-xyz'], { SPP_SOURCE_DIR: sppDir });
  assertNotContains(r.combined, 'forceSpp is not defined',
    'does NOT crash on spp: prefix lookup for unknown skill');
  assertContains(r.combined, 'not found',
    'emits "not found" for unknown spp: skill');
  assert(r.code === 1, `exits non-zero (got: ${r.code}, want: 1)`);
}

console.log('\n--- use-skill: known skill still loads ---');
{
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'review-without-install-'));
  try {
    for (const skill of ['requesting-code-review', 'subagent-driven-development']) {
      const r = run(['use-skill', skill], {
        HOME: home,
        CODEX_HOME: path.join(home, '.codex'),
        PERSONAL_SKILLS_DIR: path.resolve(__dirname, '..', 'skills'),
        SUPERPOWERS_SKILLS_DIR: '/dev/null',
        WORKFLOW_STATE_FILE: path.join(home, 'workflow.json'),
      });
      assert(r.code === 0, skill + ' loads from source with no installation');
      assertContains(r.stdout, '# Skill: ' + skill, 'review instructions are rendered');
    }
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }

  // Hermetic: do not depend on ~/.codex/skills being installed. Walk the
  // repo's domain layout the same way resolveSkillNamespace does for an
  // unprefixed name (personal dir -> findSkillInSourceRepo).
  const repoSkills = path.resolve(__dirname, '..', 'skills');
  const r = run(['use-skill', 'systematic-debugging'], {
    PERSONAL_SKILLS_DIR: repoSkills,
    SUPERPOWERS_SKILLS_DIR: '/dev/null',
  });
  assertNotContains(r.combined, 'forceSpp is not defined',
    'known-skill path does not regress');
  assert(r.code === 0, `exits 0 on known skill (got: ${r.code}, want: 0)`);
  assertContains(r.stdout, '# Skill: systematic-debugging',
    'emits skill header on stdout');
}

console.log('\n--- use-skill: preserve native tool names and report MCP requirements ---');
{
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'use-skill-tools-'));
  try {
    const skills = path.join(home, '.codex', 'skills');
    const dir = path.join(skills, 'native-tools');
    fs.mkdirSync(dir, { recursive: true });
    const body = 'Read tool, Write tool, Edit tool, Bash tool, Skill tool, Task tool with superpowers:code-reviewer type.';
    fs.writeFileSync(path.join(dir, 'SKILL.md'), [
      '---', 'name: native-tools', 'requires_mcp: [example-server]', 'mcp_install_hint: ~/setup.sh', '---', body,
    ].join('\n'));
    const r = run(['use-skill', 'native-tools'], {
      HOME: home, USERPROFILE: home, PERSONAL_SKILLS_DIR: skills, SUPERPOWERS_SKILLS_DIR: skills,
    });
    assert(r.code === 0, 'MCP dependencies are advisory');
    assertContains(r.stdout, body, 'leaves native tool names intact');
    assertContains(r.stderr, 'Required MCP servers: example-server', 'lists declared dependencies');
    assertContains(r.stderr, path.join(home, 'setup.sh'), 'retains optional setup instructions');
    assertNotContains(r.stderr, 'MISSING MCP', 'does not assume a server is unavailable');
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
}

console.log('\n--- use-skill: no skill name argument ---');
{
  const r = run(['use-skill']);
  assertContains(r.combined, 'skill name required',
    'reports missing-argument error');
  assert(r.code === 1, `exits 1 on missing argument (got: ${r.code}, want: 1)`);
}

console.log('\n--- use-skill: spo: without SP_OVERLAY_SOURCE_DIR (early-error return shape) ---');
{
  // Regression guard for the return-shape fix: the overlay early-error path
  // previously omitted forceSpp/forceSpo from its return object. Callers that
  // destructure those flags after inspecting .error would have observed
  // undefined instead of documented booleans. The CLI surfaces the early-error
  // message verbatim, so "SP_OVERLAY_SOURCE_DIR not set" appearing without any
  // ReferenceError is proof the early return is now structurally complete.
  // SPC_SOURCE_DIR is the legacy overlay fallback, and ~/.codex/.env can set
  // either variable, so both are cleared and HOME points at an empty dir.
  const isolatedHome = fs.mkdtempSync(path.join(os.tmpdir(), 'use-skill-cli-'));
  const env = Object.assign({}, process.env, { HOME: isolatedHome, USERPROFILE: isolatedHome });
  delete env.SP_OVERLAY_SOURCE_DIR;
  delete env.SPC_SOURCE_DIR;
  const result = spawnSync('node', [CLI, 'use-skill', 'spo:any-name'], {
    env, encoding: 'utf8', timeout: 20000,
  });
  fs.rmSync(isolatedHome, { recursive: true, force: true });
  const combined = (result.stdout || '') + (result.stderr || '');
  assertNotContains(combined, 'forceSpp is not defined',
    'overlay early-error path does not crash with forceSpp ReferenceError');
  assertNotContains(combined, 'forceSpo is not defined',
    'overlay early-error path does not crash with forceSpo ReferenceError');
  assertContains(combined, 'SP_OVERLAY_SOURCE_DIR not set',
    'surfaces the documented early-error message');
}


console.log('\n--- bootstrap: still works ---');
{
  const r = run(['bootstrap']);
  assertNotContains(r.combined, 'forceSpp is not defined',
    'bootstrap does not regress');
  assert(r.code === 0, `bootstrap exits 0 (got: ${r.code}, want: 0)`);
}

console.log(`\n=== Results: ${pass} passed, ${fail} failed ===`);
process.exit(fail === 0 ? 0 : 1);
