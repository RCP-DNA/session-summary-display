const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');
const vscode = require('vscode');

const STATE_DIR = '.project-state';
const SUMMARY_FILE = path.join(STATE_DIR, 'last-session-summary.md');
const TIMELINE_FILE = path.join('docs', 'project', 'timeline.md');
const LOG_FILE = path.join(STATE_DIR, 'workspace-open-summary.log');
const REFRESH_DEBOUNCE_MS = 400;
const PLACEHOLDER = [
  '# セッションサマリー',
  '',
  '初回起動 — まだ作業記録がありません。',
  'エージェントと作業を進めると、次回起動時からここに前回の内容が表示されます。',
  '',
].join('\n');

function timestamp() {
  const now = new Date();
  const pad = (value) => String(value).padStart(2, '0');
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())} ${pad(now.getHours())}:${pad(now.getMinutes())}:${pad(now.getSeconds())}`;
}

function appendLog(root, message) {
  try {
    const logPath = path.join(root, LOG_FILE);
    fs.mkdirSync(path.dirname(logPath), { recursive: true });
    fs.appendFileSync(logPath, `[${timestamp()}] ${message}\n`, 'utf8');
  } catch (_error) {
    // Logging must not block opening the summary tab.
  }
}

function refreshSummary(root) {
  const scriptPath = path.join(root, 'scripts', 'generate-session-summary.sh');
  if (!fs.existsSync(scriptPath)) {
    return Promise.resolve();
  }

  return new Promise((resolve) => {
    execFile(scriptPath, ['--refresh'], { cwd: root }, () => resolve());
  });
}

function ensureSummaryFile(root) {
  const summaryPath = path.join(root, SUMMARY_FILE);
  if (!fs.existsSync(summaryPath)) {
    fs.mkdirSync(path.dirname(summaryPath), { recursive: true });
    fs.writeFileSync(summaryPath, PLACEHOLDER, 'utf8');
  }
  return summaryPath;
}

function summaryUri(root) {
  return vscode.Uri.file(path.join(root, SUMMARY_FILE));
}

async function reloadOpenSummary(root) {
  const uri = summaryUri(root);
  const openDoc = vscode.workspace.textDocuments.find((doc) => doc.uri.fsPath === uri.fsPath);
  if (!openDoc) {
    return;
  }

  if (openDoc.isDirty) {
    appendLog(root, 'summary tab is dirty; skipped auto-reload');
    return;
  }

  const editor = vscode.window.visibleTextEditors.find((item) => item.document.uri.fsPath === uri.fsPath);
  const refreshed = await vscode.workspace.openTextDocument(uri);
  if (editor) {
    await vscode.window.showTextDocument(refreshed, {
      viewColumn: editor.viewColumn,
      preserveFocus: true,
      preview: false,
    });
    appendLog(root, 'reloaded open summary tab after external update');
    return;
  }

  appendLog(root, 'summary document updated on disk (tab not visible)');
}

async function openSummary(root) {
  const summaryPath = ensureSummaryFile(root);
  const uri = vscode.Uri.file(summaryPath);
  const document = await vscode.workspace.openTextDocument(uri);
  await vscode.window.showTextDocument(document, {
    preview: false,
    preserveFocus: false,
  });
  appendLog(root, `opened via workspace extension ${summaryPath}`);
}

function activate(context) {
  const root = vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
  if (!root) {
    return;
  }

  const refreshScript = path.join(root, 'scripts', 'generate-session-summary.sh');
  if (!fs.existsSync(refreshScript)) {
    return;
  }

  appendLog(root, 'session-summary-display extension activate');

  let refreshTimer;
  const scheduleRefresh = (reason) => {
    clearTimeout(refreshTimer);
    refreshTimer = setTimeout(() => {
      void (async () => {
        try {
          await refreshSummary(root);
          await reloadOpenSummary(root);
          appendLog(root, `refreshed summary after ${reason}`);
        } catch (error) {
          appendLog(root, `refresh after ${reason} failed: ${error instanceof Error ? error.message : String(error)}`);
        }
      })();
    }, REFRESH_DEBOUNCE_MS);
  };

  const runStartup = async () => {
    try {
      await refreshSummary(root);
      await openSummary(root);
    } catch (error) {
      appendLog(root, `extension open failed: ${error instanceof Error ? error.message : String(error)}`);
    }
  };

  setTimeout(() => {
    void runStartup();
  }, 800);

  const timelineWatcher = vscode.workspace.createFileSystemWatcher(
    new vscode.RelativePattern(root, TIMELINE_FILE)
  );
  const summaryWatcher = vscode.workspace.createFileSystemWatcher(
    new vscode.RelativePattern(root, SUMMARY_FILE)
  );

  timelineWatcher.onDidChange(() => scheduleRefresh('timeline.md change'));
  timelineWatcher.onDidCreate(() => scheduleRefresh('timeline.md create'));
  summaryWatcher.onDidChange(() => {
    void reloadOpenSummary(root);
  });

  context.subscriptions.push(timelineWatcher, summaryWatcher, {
    dispose: () => clearTimeout(refreshTimer),
  });
}

function deactivate() {}

module.exports = {
  activate,
  deactivate,
};