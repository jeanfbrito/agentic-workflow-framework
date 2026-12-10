#!/usr/bin/env node
// PreToolUse hook for the GitNexus MCP tools.
//
// The GitNexus MCP server resolves `repo` from the directory it was started
// in, and `detect_changes` diffs that directory. In a linked worktree this
// fails in two ways: a session started inside the worktree gets "Multiple
// repositories indexed", and a session started in the main checkout diffs
// the main checkout and misses every worktree change. This hook fills in a
// missing `repo` and, for `detect_changes`, a missing `worktree`. It never
// overrides a value that the call already has.
//
// The `repo` it fills, in this order:
// 1. The checkout of the awesomeness-loop cycle that this agent session runs.
//    `state.py lock` writes it to $GITNEXUS_SCOPE_DIR/<agent pid>.json as
//    {lock file: checkout}. A mark counts only while its lock file exists and
//    names this agent pid. Two marks (two lanes) fill nothing: the call must
//    name its repo.
// 2. A linked worktree that has its own index (`.gitnexus/`): that worktree.
// 3. The main checkout, when it has an index.
//
// Auto mode denies a call whose input a hook changed, because the classifier
// reviewed the call as the model wrote it. A call that a permission allow rule
// covers skips that review, so the hook fills it as usual. For another tool in
// auto mode, the hook leaves the call unchanged and names the arguments in its
// context, for the model to pass on the next call.
const { spawnSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const REPO_TOOLS = new Set([
  'query',
  'context',
  'impact',
  'detect_changes',
  'cypher',
  'check',
  'rename',
  'explain',
  'pdg_query',
  'route_map',
  'tool_map',
  'shape_check',
  'api_impact',
  'trace',
]);
const AGENT_NAMES = new Set(['grok', 'claude', 'codex']); // the same list as state.py AGENT_NAMES

const readGitPaths = (cwd) => {
  const env = { ...process.env };
  delete env.GIT_DIR;
  delete env.GIT_WORK_TREE;
  delete env.GIT_COMMON_DIR;
  const result = spawnSync(
    'git',
    [
      'rev-parse',
      '--path-format=absolute',
      '--show-toplevel',
      '--git-dir',
      '--git-common-dir',
    ],
    { cwd, env, encoding: 'utf-8', timeout: 3000, windowsHide: true }
  );
  if (result.status !== 0) return null;
  const [toplevel, gitDir, commonDir] = result.stdout.trim().split('\n');
  if (!toplevel || !gitDir || !commonDir) return null;
  // Git prints C:/x on Windows; path.resolve gives the native C:\x. It changes nothing on POSIX.
  return { toplevel: path.resolve(toplevel), gitDir: path.resolve(gitDir), commonDir: path.resolve(commonDir) };
};

const alive = (pid) => {
  try {
    process.kill(pid, 0); // signal 0 only checks the process, on Windows too
    return true;
  } catch (error) {
    return error.code === 'EPERM';
  }
};

// The agent process (claude, codex, grok) above this hook, found the same way as state.py agent_pid().
const agentPid = () => {
  let pid = process.ppid;
  for (let i = 0; i < 12 && pid > 1; i += 1) {
    const result = spawnSync('ps', ['-o', 'ppid=,comm=', '-p', String(pid)], {
      encoding: 'utf-8',
      timeout: 1000,
    });
    const match = (result.stdout || '').trim().match(/^(\d+)\s+(.+)$/);
    if (!match) break;
    if (AGENT_NAMES.has(path.basename(match[2].trim()).toLowerCase())) return pid;
    pid = Number(match[1]);
  }
  // Git for Windows has no `ps -o`, so the walk finds nothing. Claude Code gives its pid to its hooks and shells.
  const envPid = process.env.CLAUDE_PID || '';
  return /^\d+$/.test(envPid) && alive(Number(envPid)) ? Number(envPid) : null;
};

const activeCheckouts = () => {
  const pid = agentPid();
  if (!pid) return [];
  const folder =
    process.env.GITNEXUS_SCOPE_DIR || path.join(os.homedir(), '.local', 'state', 'gitnexus-scope');
  let marks;
  try {
    marks = JSON.parse(fs.readFileSync(path.join(folder, `${pid}.json`), 'utf-8'));
  } catch {
    return [];
  }
  return Object.entries(marks || {})
    .filter(([lock, checkout]) => {
      try {
        return (
          JSON.parse(fs.readFileSync(lock, 'utf-8')).agent_pid === pid &&
          fs.existsSync(path.join(checkout, '.gitnexus'))
        );
      } catch {
        return false;
      }
    })
    .map(([, checkout]) => checkout);
};

// True when an allow rule in the user or project settings covers this MCP tool.
// shortcut: reads the user and project settings files only, not managed settings.
const allowedByRule = (toolName, project) => {
  const server = toolName.slice(0, toolName.lastIndexOf('__'));
  const config = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude');
  const files = [path.join(config, 'settings.json')];
  if (project) files.push(path.join(project, '.claude', 'settings.json'), path.join(project, '.claude', 'settings.local.json'));
  return files.some((file) => {
    let rules;
    try {
      rules = ((JSON.parse(fs.readFileSync(file, 'utf-8')) || {}).permissions || {}).allow || [];
    } catch {
      return false;
    }
    return rules.some(
      (rule) =>
        typeof rule === 'string' &&
        (rule === toolName || rule === server || (rule.endsWith('*') && toolName.startsWith(rule.slice(0, -1))))
    );
  });
};

const scope = (input) => {
  const tool = (input.tool_name || '').replace(/^mcp__gitnexus__/, '');
  const toolInput = input.tool_input || {};
  if (!REPO_TOOLS.has(tool)) return null;
  if (!input.cwd || !path.isAbsolute(input.cwd)) return null;

  const added = {};
  const context = [];
  const active = toolInput.repo ? [] : [...new Set(activeCheckouts())];
  if (active.length === 1) {
    added.repo = active[0];
    if (tool === 'detect_changes' && !toolInput.worktree) added.worktree = active[0];
    context.push(`The awesomeness-loop cycle of this session works in ${active[0]}.`);
  } else if (active.length > 1) {
    context.push(
      `Cycles of this session work in ${active.join(' and ')}. Pass repo: the path of the checkout that this call is about.`
    );
  }

  const git = readGitPaths(input.cwd);
  if (!added.repo && active.length <= 1 && git && path.basename(git.commonDir) === '.git') {
    const mainCheckout = path.dirname(git.commonDir);
    const inLinkedWorktree = path.resolve(git.gitDir) !== path.resolve(git.commonDir);
    const ownIndex = inLinkedWorktree && fs.existsSync(path.join(git.toplevel, '.gitnexus'));
    if (!toolInput.repo && ownIndex) {
      added.repo = git.toplevel;
      if (tool === 'detect_changes' && !toolInput.worktree) added.worktree = git.toplevel;
    } else {
      if (!toolInput.repo && fs.existsSync(path.join(mainCheckout, '.gitnexus'))) {
        added.repo = mainCheckout;
      }
      const repoIsThisProject =
        !toolInput.repo ||
        path.resolve(toolInput.repo) === mainCheckout ||
        toolInput.repo === path.basename(mainCheckout);
      if (tool === 'detect_changes' && !toolInput.worktree && inLinkedWorktree && repoIsThisProject) {
        added.worktree = git.toplevel;
      }
      if (inLinkedWorktree && !ownIndex && Object.keys(added).length) {
        context.push(
          'The graph index describes the main checkout at its indexed commit, not this worktree. Read the source for symbols that this branch changed.'
        );
      }
    }
  }
  if (Object.keys(added).length === 0 && context.length === 0) return null;

  const notes = Object.entries(added).map(([key, value]) => `${key}=${value}`);
  const project = process.env.CLAUDE_PROJECT_DIR || (git && git.toplevel);
  if (notes.length && input.permission_mode === 'auto' && !allowedByRule(input.tool_name, project)) {
    context.unshift(
      `GitNexus scope hook: auto mode denies a call that a hook changed, so this call runs without ${notes.join(', ')}. If its result is an error or describes another checkout, call again with these arguments.`
    );
    return { hookSpecificOutput: { hookEventName: 'PreToolUse', additionalContext: context.join(' ') } };
  }
  if (notes.length) context.unshift(`GitNexus scope hook added ${notes.join(', ')}.`);
  const output = { hookEventName: 'PreToolUse', additionalContext: context.join(' ') };
  if (notes.length) output.updatedInput = { ...toolInput, ...added };
  return { hookSpecificOutput: output };
};

let raw = '';
process.stdin.on('data', (chunk) => {
  raw += chunk;
});
process.stdin.on('end', () => {
  try {
    const output = scope(JSON.parse(raw));
    if (output) process.stdout.write(JSON.stringify(output));
  } catch {
    // A hook failure must never block a GitNexus call.
  }
});
