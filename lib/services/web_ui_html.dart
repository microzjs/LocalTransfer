String buildOfflineWebUiHtml({
  required String deviceName,
  required String deviceTypeLabel,
}) {
  final safeName = _escapeHtml(deviceName);
  final safeType = _escapeHtml(deviceTypeLabel);
  return '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>LocalTransfer 网页互传 - $safeName</title>
<style>
  :root {
    --bg: #0f172a;
    --card: #1e293b;
    --card-border: #334155;
    --text: #f1f5f9;
    --muted: #94a3b8;
    --accent: #06b6d4;
    --accent-hover: #22d3ee;
    --ok: #10b981;
    --err: #ef4444;
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", "PingFang SC", sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.5;
    padding: 16px;
  }
  .container { max-width: 780px; margin: 0 auto; }
  .header {
    display: flex; align-items: center; justify-content: space-between;
    padding: 18px 20px; background: var(--card);
    border: 1px solid var(--card-border); border-radius: 14px;
    margin-bottom: 16px;
  }
  .brand { font-size: 20px; font-weight: 700; color: var(--accent); }
  .peer { font-size: 13px; color: var(--muted); margin-top: 2px; }
  .badge {
    font-size: 12px; padding: 4px 10px; border-radius: 999px;
    background: rgba(6,182,212,0.16); color: var(--accent);
    border: 1px solid rgba(6,182,212,0.35);
  }
  .card {
    background: var(--card); border: 1px solid var(--card-border);
    border-radius: 14px; padding: 18px 20px; margin-bottom: 16px;
  }
  .card h2 { font-size: 16px; margin-bottom: 12px; font-weight: 600; }
  .dropzone {
    border: 2px dashed var(--card-border); border-radius: 12px;
    padding: 28px 16px; text-align: center; cursor: pointer;
    transition: border-color .15s, background .15s;
  }
  .dropzone.over { border-color: var(--accent); background: rgba(6,182,212,0.08); }
  .dropzone p { color: var(--muted); font-size: 14px; margin-top: 6px; }
  .btn {
    display: inline-flex; align-items: center; justify-content: center;
    padding: 10px 18px; border-radius: 10px; border: none;
    background: var(--accent); color: #082f49; font-weight: 600;
    font-size: 14px; cursor: pointer; text-decoration: none;
  }
  .btn:hover { background: var(--accent-hover); }
  .btn:disabled { opacity: 0.5; cursor: not-allowed; }
  .btn-secondary {
    background: #334155; color: var(--text);
  }
  .btn-secondary:hover { background: #475569; }
  textarea {
    width: 100%; min-height: 96px; padding: 12px; border-radius: 10px;
    border: 1px solid var(--card-border); background: #0f172a;
    color: var(--text); font-size: 14px; resize: vertical; outline: none;
  }
  textarea:focus { border-color: var(--accent); }
  .row { display: flex; gap: 10px; align-items: center; margin-top: 12px; flex-wrap: wrap; }
  .progress-wrap { margin-top: 14px; display: none; }
  .progress-bar {
    height: 8px; background: #0f172a; border-radius: 999px; overflow: hidden;
  }
  .progress-fill {
    height: 100%; width: 0%; background: var(--accent); transition: width .1s;
  }
  .status { font-size: 13px; margin-top: 8px; color: var(--muted); word-break: break-all; }
  .status.ok { color: var(--ok); }
  .status.err { color: var(--err); }
  .share-list { display: flex; flex-direction: column; gap: 10px; }
  .share-item {
    display: flex; align-items: center; justify-content: space-between; gap: 12px;
    padding: 12px 14px; border-radius: 10px; background: #0f172a;
    border: 1px solid var(--card-border);
  }
  .share-info { min-width: 0; flex: 1; }
  .share-title { font-size: 14px; font-weight: 600; word-break: break-all; }
  .share-sub { font-size: 12px; color: var(--muted); margin-top: 2px; word-break: break-all; }
  .empty { color: var(--muted); font-size: 13px; padding: 8px 0; }
</style>
</head>
<body>
<div class="container">
  <div class="header">
    <div>
      <div class="brand">LocalTransfer 网页互传</div>
      <div class="peer">当前连接设备：$safeName（$safeType）</div>
    </div>
    <span class="badge">纯局域网直连</span>
  </div>

  <div class="card">
    <h2>发送文字 / 链接到 $safeName</h2>
    <textarea id="textInput" placeholder="在此输入要发送的文字或链接地址..."></textarea>
    <div class="row">
      <button class="btn" id="sendTextBtn" onclick="sendText()">发送文字</button>
      <button class="btn btn-secondary" onclick="document.getElementById('textInput').value=''">清空</button>
      <label style="display:inline-flex;align-items:center;gap:6px;font-size:13px;color:var(--muted);cursor:pointer;">
        <input type="checkbox" id="linkHelperChk" /> 链接助手
      </label>
      <span class="status" id="textStatus"></span>
    </div>
  </div>

  <div class="card">
    <h2>发送文件到 $safeName</h2>
    <div class="dropzone" id="dropzone" onclick="document.getElementById('fileInput').click()">
      <div style="font-size:15px;font-weight:600;">点击选择文件，或将文件拖放到此处</div>
      <p>支持任意格式文件、多文件批量上传，纯内网直传不经过云端</p>
      <input type="file" id="fileInput" multiple style="display:none" />
    </div>
    <div class="progress-wrap" id="uploadProgressWrap">
      <div class="progress-bar"><div class="progress-fill" id="uploadFill"></div></div>
      <div class="status" id="uploadStatus">准备上传...</div>
    </div>
  </div>

  <div class="card">
    <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:12px;">
      <h2 style="margin:0;">从 $safeName 下载 / 获取内容</h2>
      <button class="btn btn-secondary" style="padding:6px 12px;font-size:12px;" onclick="loadShares()">刷新列表</button>
    </div>
    <div id="shareList" class="share-list">
      <div class="empty">正在加载...</div>
    </div>
  </div>
</div>

<script>
const fileInput = document.getElementById('fileInput');
const dropzone = document.getElementById('dropzone');

dropzone.addEventListener('dragover', (e) => { e.preventDefault(); dropzone.classList.add('over'); });
dropzone.addEventListener('dragleave', () => dropzone.classList.remove('over'));
dropzone.addEventListener('drop', (e) => {
  e.preventDefault();
  dropzone.classList.remove('over');
  if (e.dataTransfer && e.dataTransfer.files.length) uploadFiles(e.dataTransfer.files);
});
fileInput.addEventListener('change', () => {
  if (fileInput.files.length) uploadFiles(fileInput.files);
  fileInput.value = '';
});

function formatBytes(b) {
  if (b < 1024) return b + ' B';
  if (b < 1048576) return (b / 1024).toFixed(1) + ' KB';
  if (b < 1073741824) return (b / 1048576).toFixed(2) + ' MB';
  return (b / 1073741824).toFixed(2) + ' GB';
}

async function sendText() {
  const input = document.getElementById('textInput');
  const status = document.getElementById('textStatus');
  const btn = document.getElementById('sendTextBtn');
  const text = input.value.trim();
  if (!text) { status.className = 'status err'; status.textContent = '请输入内容'; return; }
  btn.disabled = true;
  status.className = 'status';
  status.textContent = '正在发送...';
  try {
    const openWithApp = !!document.getElementById('linkHelperChk').checked;
    const res = await fetch('/api/v1/send-text', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ senderId: 'web-client', senderName: '网页浏览器', text, openWithApp })
    });
    if (res.ok) {
      status.className = 'status ok';
      status.textContent = '发送成功';
      input.value = '';
    } else {
      const msg = await res.text();
      status.className = 'status err';
      status.textContent = '发送失败：' + (msg || res.status);
    }
  } catch (e) {
    status.className = 'status err';
    status.textContent = '网络错误：' + e.message;
  } finally {
    btn.disabled = false;
  }
}

async function uploadFiles(fileList) {
  const wrap = document.getElementById('uploadProgressWrap');
  const fill = document.getElementById('uploadFill');
  const status = document.getElementById('uploadStatus');
  wrap.style.display = 'block';

  const files = Array.from(fileList);
  for (let i = 0; i < files.length; i++) {
    const f = files[i];
    status.className = 'status';
    status.textContent = '正在发送 (' + (i + 1) + '/' + files.length + ')：' + f.name + ' (' + formatBytes(f.size) + ')';
    fill.style.width = '0%';
    const ok = await uploadSingleFile(f, (pct) => {
      fill.style.width = pct.toFixed(1) + '%';
    });
    if (!ok) {
      status.className = 'status err';
      status.textContent = '上传失败或被对方拒绝：' + f.name;
      return;
    }
  }
  fill.style.width = '100%';
  status.className = 'status ok';
  status.textContent = '全部 ' + files.length + ' 个文件发送完成！';
}

function uploadSingleFile(file, onProgress) {
  return new Promise((resolve) => {
    const xhr = new XMLHttpRequest();
    const url = '/api/v1/web-upload?fileName=' + encodeURIComponent(file.name) + '&size=' + file.size;
    xhr.open('POST', url, true);
    xhr.upload.onprogress = (e) => {
      if (e.lengthComputable && e.total > 0) onProgress((e.loaded / e.total) * 100);
    };
    xhr.onload = () => resolve(xhr.status >= 200 && xhr.status < 300);
    xhr.onerror = () => resolve(false);
    xhr.send(file);
  });
}

async function loadShares() {
  const list = document.getElementById('shareList');
  try {
    const res = await fetch('/api/v1/web-shares');
    const items = await res.json();
    if (!items.length) {
      list.innerHTML = '<div class="empty">对方暂未添加可供下载的分享文件或文本。可在对方软件的「网页互传」页面添加。</div>';
      return;
    }
    list.innerHTML = '';
    for (const item of items) {
      const row = document.createElement('div');
      row.className = 'share-item';
      const info = document.createElement('div');
      info.className = 'share-info';
      const title = document.createElement('div');
      title.className = 'share-title';
      title.textContent = item.isText ? '文本 / 链接' : item.title;
      const sub = document.createElement('div');
      sub.className = 'share-sub';
      sub.textContent = item.isText ? (item.textContent || '') : formatBytes(item.size || 0);
      info.appendChild(title);
      info.appendChild(sub);
      row.appendChild(info);

      if (item.isText) {
        const btn = document.createElement('button');
        btn.className = 'btn';
        btn.textContent = '复制';
        btn.onclick = () => copyText(item.textContent || '', btn);
        row.appendChild(btn);
      } else {
        const a = document.createElement('a');
        a.className = 'btn';
        a.href = '/api/v1/web-download?id=' + encodeURIComponent(item.id);
        a.textContent = '下载';
        row.appendChild(a);
      }
      list.appendChild(row);
    }
  } catch (e) {
    list.innerHTML = '<div class="empty">加载失败：' + e.message + '</div>';
  }
}

async function copyText(txt, btn) {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(txt);
    } else {
      const ta = document.createElement('textarea');
      ta.value = txt;
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      document.body.removeChild(ta);
    }
    const old = btn.textContent;
    btn.textContent = '已复制';
    setTimeout(() => btn.textContent = old, 1500);
  } catch (_) {}
}

loadShares();
</script>
</body>
</html>''';
}

String _escapeHtml(String input) {
  return input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
