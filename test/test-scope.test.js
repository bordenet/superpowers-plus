#!/usr/bin/env node
'use strict';

// Deterministic blast-radius planner: full suite only by exception.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '..');
const planner = path.join(root, 'tools/test-scope.py');

function plan(args, cwd = root) {
  const result = spawnSync('python3', [planner, '--plan', ...args], {
    cwd,
    encoding: 'utf8',
  });
  assert.equal(result.status, 0, result.stderr || result.stdout);
  return JSON.parse(result.stdout);
}

function write(file, body) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, body);
}

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'test-scope-'));
try {
  write(path.join(fixture, 'CHANGELOG.md'), '# Changelog\n');
  write(path.join(fixture, 'docs/GUIDE.md'), '# Guide\n');
  write(path.join(fixture, 'tools/ship.sh'), '#!/usr/bin/env bash\necho ship\n');
  write(path.join(fixture, 'tools/orphan.sh'), '#!/usr/bin/env bash\necho orphan\n');
  write(path.join(fixture, 'tools/test-all.sh'), '#!/usr/bin/env bash\necho full\n');
  write(path.join(fixture, 'test/ship.bats'), '#!/usr/bin/env bats\n@test "ship" { grep -q ship tools/ship.sh; }\n');
  write(path.join(fixture, 'test/unrelated.bats'), '#!/usr/bin/env bats\n@test "other" { true; }\n');
  write(path.join(fixture, 'test/skill-router.test.js'), 'console.log("router")\n');
  write(path.join(fixture, 'skills/demo/example/skill.md'), '---\nname: example\n---\n# example\n');

  const changelog = plan(['--root', fixture, '--files', 'CHANGELOG.md']);
  assert.equal(changelog.mode, 'none');
  assert.deepEqual(changelog.run.bats, []);
  assert.deepEqual(changelog.run.node, []);
  assert.equal(changelog.run.full, false);
  assert.equal(changelog.run.ip_scan, true);

  const docs = plan(['--root', fixture, '--files', 'CHANGELOG.md', 'docs/GUIDE.md']);
  assert.equal(docs.mode, 'none');

  const ship = plan(['--root', fixture, '--files', 'tools/ship.sh']);
  assert.equal(ship.mode, 'scoped');
  assert.deepEqual(ship.run.bats, ['test/ship.bats']);
  assert.ok(!ship.run.bats.includes('test/unrelated.bats'));
  assert.deepEqual(ship.run.shellcheck, ['tools/ship.sh']);
  assert.equal(ship.run.full, false);

  const harness = plan(['--root', fixture, '--files', 'tools/test-all.sh']);
  assert.equal(harness.mode, 'full');
  assert.equal(harness.run.full, true);

  const orphan = plan(['--root', fixture, '--files', 'tools/orphan.sh']);
  assert.equal(orphan.mode, 'full');
  assert.match(orphan.reason, /unmapped/);

  const forced = plan(['--root', fixture, '--files', 'CHANGELOG.md', '--full']);
  assert.equal(forced.mode, 'full');

  const skill = plan(['--root', fixture, '--files', 'skills/demo/example/skill.md']);
  assert.equal(skill.mode, 'scoped');
  assert.ok(skill.run.node.includes('test/skill-router.test.js'));

  const liveChangelog = plan(['--files', 'CHANGELOG.md']);
  assert.equal(liveChangelog.mode, 'none');
  assert.equal(liveChangelog.run.full, false);

  const liveShip = plan(['--files', 'tools/ship.sh']);
  assert.equal(liveShip.mode, 'scoped');
  assert.ok(liveShip.run.bats.includes('test/ship.bats'));
  assert.ok(!liveShip.run.bats.includes('test/slop-check.bats'));
  assert.ok(liveShip.run.bats.length <= 3, 'ship change must stay on ship tests');

  const liveGate = plan(['--files', 'tools/pre-push-test-gate.sh']);
  assert.equal(liveGate.mode, 'scoped');
  assert.ok(liveGate.run.bats.includes('test/pre-push-test-gate-timeout.bats'));

  const liveHarness = plan(['--files', '.github/workflows/test.yml']);
  assert.equal(liveHarness.mode, 'full');

  // A missing contract cannot turn scoped lint into an unchecked PATH lookup.
  const missingPolicy = spawnSync('python3', [planner, '--root', fixture, '--execute',
    '--job', 'quality', '--files', 'tools/ship.sh'], { cwd: fixture, encoding: 'utf8' });
  assert.equal(missingPolicy.status, 1);
  assert.match(missingPolicy.stderr, /validation-toolchain\.json/);
  assert.doesNotMatch(missingPolicy.stdout, /\+ shellcheck/);

  const changelogRun = spawnSync('python3', [planner, '--execute', '--job', 'quality', '--files', 'CHANGELOG.md'], {
    cwd: root,
    encoding: 'utf8',
  });
  assert.equal(changelogRun.status, 0, changelogRun.stderr || changelogRun.stdout);
  assert.match(changelogRun.stdout, /mode=none/);
  assert.doesNotMatch(changelogRun.stdout, /Skill frontmatter/);
  assert.doesNotMatch(changelogRun.stdout, /harsh-review\.sh --changed-only/);
} finally {
  fs.rmSync(fixture, { recursive: true, force: true });
}

console.log('test-scope: docs skip heavy suites; mapped code stays contained; unknown and harness changes escalate to full');
