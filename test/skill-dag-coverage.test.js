#!/usr/bin/env node
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { parseFrontmatter } = require('../lib/frontmatter');
const { parseFrontmatter: parseGraph } = require('../tools/generate-skill-dag');

// Independent of the graph parser: read the slug lists from the YAML source,
// covering both bracketed sequences spanning lines and indented block lists.
function targets(block, field) {
  const value = block.split('\n  ' + field + ':')[1];
  if (!value) return [];
  const list = value.split(/\n  \w+:/)[0].replace(/#.*$/gm, '');
  return list.match(/[a-z][a-z0-9-]*/g) || [];
}

const root = path.join(__dirname, '..');
const skills = path.join(root, 'skills');
const graph = fs.readFileSync(path.join(root, 'docs/skill-dependency-graph.md'), 'utf8');
const names = [];
const expectedEdges = new Set();
const triggers = new Map();
for (const file of fs.readdirSync(skills, { recursive: true })) {
  if (path.basename(file) !== 'skill.md') continue;
  const name = path.basename(path.dirname(file));
  names.push(name);
  const content = fs.readFileSync(path.join(skills, file), 'utf8');
  const fm = parseFrontmatter(content);
  const header = content.replace(/\r\n?/g, '\n').split('\n---')[0];
  const block = header.split('\ncoordination:\n')[1].split(/\n\S/)[0];
  if (name === 'feature-development') {
    const nine = ['brainstorming', 'think-twice', 'debate', 'progressive-code-review-gate',
      'plan-and-execute', 'requirements-validation', 'todo-management', 'output-verification',
      'verification-before-completion'];
    assert.deepEqual(parseGraph(content).coordination.enables, nine, 'all four lines of enables');
  }
  for (const prereq of targets(block, 'requires')) expectedEdges.add(prereq + ':requires:' + name);
  for (const target of targets(block, 'enables')) expectedEdges.add(name + ':enables:' + target);
  for (const target of targets(block, 'escalates_to')) expectedEdges.add(name + ':escalates to:' + target);
  for (const trigger of fm.triggers) {
    if (!triggers.has(trigger)) triggers.set(trigger, new Set());
    triggers.get(trigger).add(name);
  }
}

const nodes = new Map();
for (const [, id, label] of graph.matchAll(/^  (\w+)\["([^"]+)"\]$/gm)) {
  assert(!nodes.has(id), 'duplicate node identifier');
  const display = label.replace(/ \[internal\]$/, '');
  if (display.startsWith('Trigger: ')) {
    const matches = triggers.get(display.slice('Trigger: '.length));
    assert.equal(matches?.size, 1, 'trigger must identify one skill');
    nodes.set(id, [...matches][0]);
  } else {
    nodes.set(id, display);
  }
}
assert.equal(nodes.size, names.length, 'one Mermaid node per skill file');
assert(names.every(name => [...nodes.values()].includes(name)), 'every skill represented');
assert(graph.includes(names.length + ' skills and '), 'accurate summary');
const edges = [];
const kinds = { then: 'requires', enables: 'enables', 'escalates to': 'escalates to' };
for (const [, from, kind, to] of graph.matchAll(/^  (\w+) (?:-->|-\.->|==>)\|([^|]+)\| (\w+)$/gm)) {
  assert(nodes.has(from) && nodes.has(to), 'both endpoints declared');
  edges.push(nodes.get(from) + ':' + kinds[kind] + ':' + nodes.get(to));
}
const tables = graph.split('## Cross-Group Edges')[1].split('## Coordination Groups')[0];
const [cross, external] = tables.split('## External Handoffs');
for (const table of [cross, external]) {
  for (const [, from, kind, to] of table.matchAll(/^\| `([^`]+)` \| ([^|]+) \| `([^`]+)` \|$/gm)) {
    const local = names.includes(from) && names.includes(to);
    assert.equal(local, table === cross, 'external handoffs listed separately');
    edges.push(from + ':' + kind + ':' + to);
  }
}
assert.equal(edges.length, expectedEdges.size, 'no duplicate or missing edges');
assert(edges.every(edge => expectedEdges.delete(edge)), 'every edge matches skill metadata');

const temp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'skill-dag-'));
try {
  // Exercise check 4c in isolation, without linting the entire repository.
  const body = fs.readFileSync(path.join(root, 'tools/lib/harsh-review-body.sh'), 'utf8');
  const check = body.match(/# CHECK 4c:[\s\S]*?<<'PYEOF'\n([\s\S]*?)\nPYEOF/)[1];
  const runCheck = dir => spawnSync('python3', ['-c', check, dir], { encoding: 'utf8' });
  assert.equal(runCheck(root).status, 0, 'real registry passes Check 4c');
  fs.symlinkSync(path.join(root, 'lib'), path.join(temp, 'lib'));
  fs.mkdirSync(path.join(temp, 'docs'));
  const fixture = path.join(temp, 'docs', 'skill-dependency-graph.md');
  const addSkill = name => {
    const dir = path.join(temp, 'skills', 'demo', name);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'skill.md'), '---\nname: ' + name + '\ntriggers: ["tool"]\n---\n');
  };
  addSkill('one');
  fs.writeFileSync(fixture, '  tool["Trigger: tool"]\n');
  assert.equal(runCheck(temp).status, 0, 'unique trigger accepted');
  addSkill('two');
  fs.appendFileSync(fixture, '  other["Trigger: missing"]\n  missing["absent"]\n');
  const failed = runCheck(temp);
  assert.equal(failed.status, 1);
  assert.match(failed.stdout, /ambiguous Mermaid trigger/);
  assert.match(failed.stdout, /orphaned Mermaid trigger/);
  assert.match(failed.stdout, /orphaned Mermaid node/);

  // A missing trigger reader must not discard the other errors already collected.
  const python = execFileSync('python3', ['-c', 'import sys; print(sys.executable)'], { encoding: 'utf8' }).trim();
  const missingNode = spawnSync(python, ['-c', check, temp], {
    encoding: 'utf8', env: { ...process.env, PATH: temp },
  });
  assert.equal(missingNode.status, 1);
  assert.match(missingNode.stdout, /trigger registry unavailable/);
  assert.match(missingNode.stdout, /orphaned Mermaid node/);
  assert.doesNotMatch(missingNode.stderr, /Traceback/);

  const output = path.join(temp, 'graph.md');
  execFileSync(process.execPath, [path.join(root, 'tools/generate-skill-dag.js'), '--output', output]);
  const generated = fs.readFileSync(output, 'utf8');
  assert(generated === graph, 'regenerate docs/skill-dependency-graph.md');
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
console.log('Skill graph covers all ' + names.length + ' skills and matches the generator.');
