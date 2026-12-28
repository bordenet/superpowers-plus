#!/usr/bin/env node

// Skill Dependency Graph Generator
// Parses all skills/*/*/skill.md files, extracts coordination fields,
// and generates a Mermaid diagram showing skill relationships.
// Usage: node tools/generate-skill-dag.js

const fs = require('fs');
const path = require('path');
const { parseInlineArray, hasUnquotedClosingBracket, parseFrontmatter: parseMetadata } = require('../lib/frontmatter.js');

const SKILLS_DIR = path.join(__dirname, '..', 'skills');
const DEFAULT_OUTPUT = path.join(__dirname, '..', 'docs', 'skill-dependency-graph.md');

// Unquote a YAML scalar value: strip outer quotes and handle escapes.
function unquoteYaml(s) {
  s = s.trim();
  if (s.startsWith('"') && s.endsWith('"'))
    return s.slice(1, -1).replace(/\\"/g, '"').replace(/\\\\/g, '\\');
  if (s.startsWith("'") && s.endsWith("'"))
    return s.slice(1, -1).replace(/''/g, "'");
  return s;
}

// Numeric value of coordination.order, defaulting to 99 only when genuinely absent
// or non-numeric. Number() rather than `|| 99`, because 0 is a legitimate value (it is
// the convention for a group's hub skill). Number() rather than a typeof check, so the
// sort stays correct for any caller that hands us an order still in string form --
// parseFrontmatter above coerces it, but this function does not depend on that.
function coordinationOrderOf(skill) {
  var raw = skill.coordination ? skill.coordination.order : undefined;
  var n = Number(raw);
  return (raw === undefined || raw === null || raw === '' || !isFinite(n)) ? 99 : n;
}

// Order skills within a coordination group. Per docs/DESIGN.md: coordination.order
// ASC, then alphabetically by name. Two bugs this encodes against:
//   1. `order || 99` treats the legitimate `order: 0` (used by all 14 hub skills --
//      thinking-orchestrator, unified-commit-gate, using-superpowers, ...) as "unset"
//      and sorts the hub LAST in its own group.
//   2. Without the alpha tie-break, groups with duplicate order values (e.g. thinking's
//      brainstorming/debate) fall back to filesystem enumeration order, which is not
//      guaranteed stable across platforms.
function compareCoordinationOrder(a, b) {
  var ao = coordinationOrderOf(a);
  var bo = coordinationOrderOf(b);
  if (ao !== bo) return ao - bo;
  return a.name.localeCompare(b.name);
}

function parseFrontmatter(content) {
  // Normalize CRLF/CR to LF before parsing
  content = content.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const match = content.match(/^---\n([\s\S]*?)\n---/);
  if (!match) return null;
  try {
    const lines = match[1].split('\n');
    const result = {};
    let currentKey = null;
    let inCoordination = false;
    let coordObj = {};
    let coordCurrentKey = null;

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line.startsWith('coordination:')) {
        inCoordination = true;
        coordObj = {};
        coordCurrentKey = null;
        continue;
      }
      if (inCoordination) {
        if (line.match(/^[a-z]/)) {
          inCoordination = false;
          coordCurrentKey = null;
          result.coordination = coordObj;
        } else {
          // Multiline list item: "    - value"
          const listItemMatch = line.match(/^\s+-\s+(.+)$/);
          if (listItemMatch && coordCurrentKey) {
            const item = unquoteYaml(listItemMatch[1].trim());
            if (!Array.isArray(coordObj[coordCurrentKey])) {
              coordObj[coordCurrentKey] = [];
            }
            if (item) coordObj[coordCurrentKey].push(item);
            continue;
          }
          const coordMatch = line.match(/^\s+(\w+):\s*(.*)$/);
          if (coordMatch) {
            coordCurrentKey = coordMatch[1];
            let val = coordMatch[2].trim();
            if (val.startsWith('[')) {
              // A flow sequence may wrap onto further indented YAML lines.
              while (!hasUnquotedClosingBracket(val) && i + 1 < lines.length && /^\s/.test(lines[i + 1])) {
                val += ' ' + lines[++i].trim();
              }
              if (!hasUnquotedClosingBracket(val)) {
                throw new Error('Unclosed coordination list: ' + coordCurrentKey);
              }
              val = parseInlineArray(val).filter(Boolean); // drop empty strings
            } else if (val === '' || val === undefined) {
              // Empty value — may be followed by multiline list items
              val = [];
            } else if (val === 'true') val = true;
            else if (val === 'false') val = false;
            else if (/^-?\d+(\.\d+)?$/.test(val)) val = Number(val);
            else val = unquoteYaml(val);
            coordObj[coordCurrentKey] = val;
          }
        }
      }
      const keyMatch = line.match(/^(\w+):\s*(.*)$/);
      if (keyMatch && !inCoordination) {
        let val = keyMatch[2].trim();
        if (val.startsWith('[')) {
          val = parseInlineArray(val).filter(Boolean);
        }
        result[keyMatch[1]] = (typeof val === 'string') ? unquoteYaml(val) : val;
      }
    }
    if (inCoordination) result.coordination = coordObj;
    return result;
  } catch (e) {
    return null;
  }
}

function findSkillFiles(dir) {
  const files = [];
  try {
    const entries = fs.readdirSync(dir, { withFileTypes: true });
    for (const entry of entries) {
      const fullPath = path.join(dir, entry.name);
      if (entry.isDirectory() && !entry.name.startsWith('_')) {
        files.push(...findSkillFiles(fullPath));
      } else if (entry.name === 'skill.md') {
        files.push(fullPath);
      }
    }
  } catch (e) {}
  return files;
}

function extractSkillData() {
  const skillFiles = findSkillFiles(SKILLS_DIR);
  const skills = [];
  for (const file of skillFiles) {
    const content = fs.readFileSync(file, 'utf8');
    const fm = parseFrontmatter(content);
    if (fm && fm.name) {
      // Warn about malformed coordination metadata
      if (fm.coordination && !fm.coordination.group) {
        console.error('WARNING: ' + fm.name + ' has coordination block but missing group — skipped from DAG');
      }
      const { triggers } = parseMetadata(content);
      skills.push({
        name: fm.name,
        path: path.relative(SKILLS_DIR, file),
        coordination: fm.coordination || null,
        triggers,
      });
    }
  }
  return skills;
}

// CLI setup skills expose the tool itself as a trigger alongside "install <tool>".
// Use that public trigger consistently in diagrams, tables and handoffs.
function graphLabels(skills) {
  const labels = new Map();
  for (const { name, triggers } of skills) {
    const tool = triggers.find(t => /^[a-z][a-z0-9-]*$/.test(t) && triggers.includes('install ' + t));
    if (tool && skills.filter(s => s.triggers.includes(tool)).length !== 1) {
      throw new Error('Ambiguous CLI trigger in skill graph');
    }
    labels.set(name, tool ? 'Trigger: ' + tool : name);
  }
  return labels;
}

function formatGroupName(name) {
  return name.split('-').map(w => w.charAt(0).toUpperCase() + w.slice(1)).join(' ');
}

// One large graph.TD with every group as a subgraph is unreadable at
// GitHub's rendering width (the failure mode this replaces). Instead: one
// small flowchart PER coordination.group (internal edges only), plus a
// separate table of edges that cross group boundaries so no information is
// lost -- decomposition instead of density.
function generateMermaidByGroup(skills) {
  const labels = graphLabels(skills);
  const ids = new Map();
  for (const [name, label] of labels) {
    const id = label.replace(/^Trigger: /, 'trigger_').replace(/-/g, '_');
    if ([...ids.values()].includes(id)) throw new Error('Duplicate skill graph node identifier');
    ids.set(name, id);
  }
  const groups = {};
  const skillGroup = {}; // name -> group, for cross-edge classification

  for (const skill of skills) {
    if (skill.coordination && skill.coordination.group) {
      if (!groups[skill.coordination.group]) groups[skill.coordination.group] = [];
      groups[skill.coordination.group].push(skill);
      skillGroup[skill.name] = skill.coordination.group;
    }
  }

  for (const group of Object.values(groups)) {
    group.sort(compareCoordinationOrder);
  }

  const crossEdges = [];
  const groupDiagrams = [];

  for (const groupKey of Object.keys(groups).sort()) {
    const groupSkills = groups[groupKey];
    const lines = ['flowchart LR'];
    for (const skill of groupSkills) {
      const nodeId = ids.get(skill.name);
      const label = labels.get(skill.name) + (skill.coordination.internal ? ' [internal]' : '');
      lines.push('  ' + nodeId + '["' + label + '"]');
    }

    const edges = {};
    for (const skill of groupSkills) {
      const fromId = ids.get(skill.name);

      // requires: dashed arrow FROM required skill TO this skill (required runs first)
      for (const req of skill.coordination.requires || []) {
        if (skillGroup[req] !== groupKey) {
          crossEdges.push({ from: req, to: skill.name, type: 'requires' });
          continue;
        }
        const reqId = ids.get(req);
        const edge = reqId + '-.->' + fromId;
        if (!edges[edge]) { lines.push('  ' + reqId + ' -.->|then| ' + fromId); edges[edge] = true; }
      }

      // enables: solid arrow FROM this skill TO enabled skill
      for (const en of skill.coordination.enables || []) {
        if (skillGroup[en] !== groupKey) {
          crossEdges.push({ from: skill.name, to: en, type: 'enables' });
          continue;
        }
        const enId = ids.get(en);
        const edge = fromId + '-->' + enId;
        if (!edges[edge]) { lines.push('  ' + fromId + ' -->|enables| ' + enId); edges[edge] = true; }
      }

      // escalates_to: thick arrow FROM this skill TO fallback
      for (const esc of skill.coordination.escalates_to || []) {
        if (skillGroup[esc] !== groupKey) {
          crossEdges.push({ from: skill.name, to: esc, type: 'escalates to' });
          continue;
        }
        const escId = ids.get(esc);
        const edge = fromId + '==>' + escId;
        if (!edges[edge]) { lines.push('  ' + fromId + ' ==>|escalates to| ' + escId); edges[edge] = true; }
      }
    }

    groupDiagrams.push({
      key: groupKey,
      name: formatGroupName(groupKey),
      purpose: getGroupPurpose(groupKey),
      count: groupSkills.length,
      mermaid: lines.join('\n'),
    });
  }

  // De-dup cross edges (same from/to/type can be recorded twice: once from
  // the source group's skip, once implicitly if the target also references
  // it) -- keyed on the triple.
  const seen = {};
  const dedupedCrossEdges = crossEdges.filter(function(e) {
    const k = e.from + '|' + e.type + '|' + e.to;
    if (seen[k]) return false;
    seen[k] = true;
    return true;
  });

  const crossGroup = [];
  const external = [];
  for (const edge of dedupedCrossEdges) {
    const local = labels.has(edge.from) && labels.has(edge.to);
    const target = local ? crossGroup : external;
    target.push({ ...edge, from: labels.get(edge.from) || edge.from, to: labels.get(edge.to) || edge.to });
  }
  return { groupDiagrams, labels, crossEdges: crossGroup, external };
}

function getGroupPurpose(group) {
  var purposes = {
    'commit-gates': 'Quality checks before git commit',
    'wiki-pipeline': 'Wiki authoring quality pipeline',
    'stuck-escalation': 'Getting unstuck when blocked',
    'completion-gate': 'Verification and TODO maintenance before claiming done',
    'thinking': 'Metacognition and thinking orchestration',
  };
  return purposes[group] || 'Coordinated skill group';
}

function generateMarkdown(skills, dag) {
  var coordinated = skills.filter(function(s) { return s.coordination && s.coordination.group; });
  var groupSet = {};
  coordinated.forEach(function(s) { groupSet[s.coordination.group] = true; });
  var groups = Object.keys(groupSet).filter(function(g) { return g && g !== 'undefined'; }).sort();

  var groupTable = groups.map(function(g) {
    var gSkills = coordinated.filter(function(s) { return s.coordination.group === g; })
      .sort(compareCoordinationOrder);
    var names = gSkills.map(function(s) { return '`' + dag.labels.get(s.name) + '`'; }).join(', ');
    return '| ' + formatGroupName(g) + ' | ' + names + ' | ' + getGroupPurpose(g) + ' |';
  }).join('\n');

  var groupDiagramSections = dag.groupDiagrams.map(function(gd) {
    return '### ' + gd.name + ' (' + gd.count + ')\n\n' +
      gd.purpose + '\n\n' +
      '```mermaid\n' + gd.mermaid + '\n```\n';
  }).join('\n');

  function edgeTable(edges) {
    return edges.length
      ? edges
        .sort(function(a, b) { return a.from.localeCompare(b.from); })
        .map(function(e) { return '| `' + e.from + '` | ' + e.type + ' | `' + e.to + '` |'; })
        .join('\n')
      : '| _none_ | | |';
  }

  return '# Skill Dependency Graph\n\n' +
    '> **Auto-generated** by `tools/generate-skill-dag.js`\n' +
    '> CLI setup skills are identified by their unique tool trigger.\n\n' +
    'This document visualizes the coordination relationships between skills in superpowers-plus. ' +
    'One diagram per `coordination.group` (internal edges only) -- a single graph with all ' +
    (skills.length) + ' skills and every cross-group edge is unreadable at GitHub\'s rendering ' +
    'width, so edges that cross group boundaries are listed in ' +
    '[Cross-Group Edges](#cross-group-edges) below instead of drawn.\n\n' +
    '## Diagrams by Group\n\n' +
    groupDiagramSections + '\n' +
    '## Cross-Group Edges\n\n' +
    'Edges whose source and target skills belong to different coordination groups -- not drawn above to keep each group\'s diagram readable.\n\n' +
    '| From | Edge | To |\n' +
    '|------|------|-----|' + '\n' +
    edgeTable(dag.crossEdges) + '\n\n' +
    '## External Handoffs\n\n' +
    'These coordination targets are outside the local skill catalog.\n\n' +
    '| From | Edge | To |\n' +
    '|------|------|-----|\n' +
    edgeTable(dag.external) + '\n\n' +
    '## Coordination Groups\n\n' +
    '| Group | Skills | Purpose |\n' +
    '|-------|--------|---------|' + '\n' +
    groupTable + '\n\n' +
    '## Legend\n\n' +
    '| Edge Type | Meaning |\n' +
    '|-----------|---------|' + '\n' +
    '| `-->` solid | "enables" — this skill unlocks the next |\n' +
    '| `-.->` dashed (`then`) | The From skill runs first. The To skill requires it. |\n' +
    '| `==>` thick | "escalates to" — fallback if insufficient |\n' +
    '| `[internal]` | Not user-invocable; called by other skills |\n\n' +
    '## Namespaced Triggers\n\n' +
    'Skills now support namespaced triggers (`domain:action`) for disambiguation:\n\n' +
    '| Domain | Example Triggers |\n' +
    '|--------|------------------|' + '\n' +
    '| `commit:` | `commit:pre-check`, `commit:style`, `commit:language`, `commit:ip-audit` |\n' +
    '| `wiki:` | `wiki:create`, `wiki:update`, `wiki:edit-internal`, `wiki:verify-links` |\n' +
    '| `stuck:` | `stuck:reasoning`, `stuck:research`, `stuck:knowledge` |\n\n' +
    '## Regenerating This Document\n\n' +
    '```bash\nnode tools/generate-skill-dag.js\n```\n';
}

function main() {
  var skills = extractSkillData();
  var dag = generateMermaidByGroup(skills);
  var markdown = generateMarkdown(skills, dag);

  var outputPath = process.argv[2] === '--output' ? process.argv[3] : DEFAULT_OUTPUT;
  var outputDir = path.dirname(outputPath);
  if (!fs.existsSync(outputDir)) fs.mkdirSync(outputDir, { recursive: true });
  fs.writeFileSync(outputPath, markdown);

  console.log('Generated skill dependency graph: ' + outputPath);
  console.log('  - ' + skills.length + ' total skills');
  console.log('  - ' + skills.filter(function(s) { return s.coordination; }).length + ' with coordination');
}

// Exported for test/skill-dag-order.test.js. Running the file directly still
// regenerates the document, so `node tools/generate-skill-dag.js` is unchanged.
module.exports = { compareCoordinationOrder, coordinationOrderOf, parseFrontmatter };

if (require.main === module) main();
