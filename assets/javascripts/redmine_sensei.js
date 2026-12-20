/* Redmine Sensei — small, dependency-free behaviour layer.
   No framework, no build step, no regular expressions. Everything degrades to a
   working plain form if this file fails to load. */
(function () {
  'use strict';

  function ready(fn) {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', fn);
    } else {
      fn();
    }
  }

  function boxesOf(scope) {
    return Array.prototype.slice.call(scope.querySelectorAll('input[name="ids[]"]'));
  }

  function updateBulk(form, master, counter, submit) {
    var boxes = boxesOf(form);
    var checked = boxes.filter(function (box) { return box.checked; }).length;

    if (master) {
      master.checked = boxes.length > 0 && checked === boxes.length;
      master.indeterminate = checked > 0 && checked < boxes.length;
      master.disabled = boxes.length === 0;
    }

    if (counter) {
      counter.textContent = checked + ' / ' + boxes.length;
    }

    if (submit) {
      submit.disabled = checked === 0;
      submit.setAttribute('aria-disabled', checked === 0 ? 'true' : 'false');
    }
  }

  function initBulk() {
    var form = document.getElementById('sensei-bulk-form');
    if (!form) { return; }

    var master = document.getElementById('sensei-bulk-toggle');
    var counter = document.querySelector('[data-sensei-bulk-count]');
    var submit = form.querySelector('[data-sensei-bulk-submit]');

    function refresh() { updateBulk(form, master, counter, submit); }

    boxesOf(form).forEach(function (box) {
      box.addEventListener('change', refresh);
    });

    if (master) {
      master.addEventListener('change', function () {
        boxesOf(form).forEach(function (box) { box.checked = master.checked; });
        refresh();
      });
    }

    refresh();
  }

  function initAutoSubmit() {
    Array.prototype.forEach.call(document.querySelectorAll('[data-sensei-autosubmit]'), function (control) {
      control.addEventListener('change', function () {
        if (control.form) { control.form.submit(); }
      });
    });
  }

  function initLongText() {
    Array.prototype.forEach.call(document.querySelectorAll('[data-sensei-expand]'), function (node) {
      node.addEventListener('keydown', function (event) {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          node.click();
        }
      });
    });
  }

  // The mode is only meaningful while the plugin is enabled, so the row is
  // hidden when the master switch is off. Server side still normalises any value
  // it receives, so hiding the row is presentation only.
  function initModeRow() {
    var toggle = document.querySelector('[data-sensei-enabled-toggle]');
    var row = document.querySelector('[data-sensei-mode-row]');
    if (!toggle || !row) { return; }

    function refresh() {
      row.style.display = toggle.checked ? '' : 'none';
    }

    toggle.addEventListener('change', refresh);
    refresh();
  }

  // AWS credentials belong to Bedrock only, so the block follows the protocol
  // select instead of sitting on the page for every provider.
  function initProtocolFields() {
    var select = document.querySelector('[name="settings[protocol]"]');
    var box = document.querySelector('[data-sensei-aws-fields]');
    var envelope = document.querySelector('[data-sensei-bedrock-envelope-row]');
    if (!select || (!box && !envelope)) { return; }

    function refresh() {
      var bedrock = select.value === 'bedrock';
      if (box) { box.style.display = bedrock ? '' : 'none'; }
      if (envelope) { envelope.style.display = bedrock ? '' : 'none'; }
    }

    select.addEventListener('change', refresh);
    refresh();
  }

  // ---- Ask panel streaming -------------------------------------------------
  //
  // Server-sent events over fetch, so the answer appears while the provider is
  // still writing it. Without fetch streaming the form keeps its normal submit,
  // which the server still answers with a redirect.

  function parseBlock(block, onEvent) {
    var name = 'message';
    var data = '';
    block.split('\n').forEach(function (line) {
      if (line.indexOf('event:') === 0) {
        name = line.slice(6).trim();
      } else if (line.indexOf('data:') === 0) {
        data += line.slice(5).trim();
      }
    });
    if (data === '') { return; }

    var payload;
    try { payload = JSON.parse(data); } catch (error) { return; }
    onEvent(name, payload);
  }

  function readEvents(stream, onEvent) {
    var reader = stream.getReader();
    var decoder = new TextDecoder();
    var buffer = '';

    function drain() {
      var boundary = buffer.indexOf('\n\n');
      while (boundary >= 0) {
        var block = buffer.slice(0, boundary);
        buffer = buffer.slice(boundary + 2);
        parseBlock(block, onEvent);
        boundary = buffer.indexOf('\n\n');
      }
    }

    function pump() {
      return reader.read().then(function (result) {
        if (result.done) { drain(); return; }
        buffer += decoder.decode(result.value, { stream: true });
        drain();
        return pump();
      });
    }

    return pump();
  }

  function initChatStream() {
    var form = document.getElementById('sensei-chat-form');
    if (!form) { return; }
    if (!window.fetch || !window.ReadableStream || !window.TextDecoder) { return; }

    var url = form.getAttribute('data-sensei-stream-url');
    var token = form.getAttribute('data-sensei-csrf');
    var streamingLabel = form.getAttribute('data-sensei-streaming') || '';
    var failedLabel = form.getAttribute('data-sensei-stream-failed') || '';
    var live = document.getElementById('sensei-chat-live');
    var field = document.getElementById('sensei-chat-question');
    var submit = form.querySelector('[data-sensei-chat-submit]');
    if (!url || !live || !field) { return; }

    var busy = false;

    function finish() {
      busy = false;
      if (submit) { submit.disabled = false; }
    }

    form.addEventListener('submit', function (event) {
      var question = field.value.trim();
      if (busy || question === '') { return; }

      event.preventDefault();
      busy = true;
      if (submit) { submit.disabled = true; }
      live.setAttribute('data-sensei-state', 'streaming');
      live.textContent = streamingLabel;

      var body = new FormData();
      body.append('question', question);
      body.append('authenticity_token', token || '');

      window.fetch(url, {
        method: 'POST',
        body: body,
        credentials: 'same-origin',
        headers: { 'X-CSRF-Token': token || '', 'Accept': 'text/event-stream' }
      }).then(function (response) {
        if (!response.ok || !response.body) { throw new Error('stream unavailable'); }

        return readEvents(response.body, function (name, payload) {
          if (name === 'delta') {
            live.textContent += payload.delta || '';
          } else if (name === 'error') {
            live.setAttribute('data-sensei-state', 'error');
            live.textContent = payload.error || failedLabel;
            finish();
          } else if (name === 'done') {
            // The stored conversation is the one source of truth for citations and
            // the proposal link, so show it rather than rebuild it in script.
            window.location.reload();
          }
        });
      }).catch(function () {
        live.setAttribute('data-sensei-state', 'error');
        live.textContent = failedLabel;
        finish();
      });
    });

    // Ctrl/Cmd+Enter sends, matching the rest of Redmine's text areas.
    field.addEventListener('keydown', function (event) {
      if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) {
        event.preventDefault();
        form.dispatchEvent(new Event('submit', { cancelable: true, bubbles: true }));
      }
    });
  }

  // The Auto-generate button on the MCP tab: fetches a fresh token, fills the
  // token field and ticks the two endpoint switches. It never saves by itself —
  // the settings form's own Apply does, so the button changes no setting behind
  // the form's back.
  function initMcpGenerate() {
    var button = document.getElementById('sensei_mcp_generate');
    if (!button || !window.fetch) { return; }

    var field = document.getElementById('settings_mcp_server_token');
    var status = document.getElementById('sensei_mcp_generate_status');
    var url = button.getAttribute('data-url');
    var csrf = document.querySelector('meta[name="csrf-token"]');

    button.addEventListener('click', function () {
      button.disabled = true;
      window.fetch(url, {
        method: 'POST',
        credentials: 'same-origin',
        headers: {
          'X-CSRF-Token': csrf ? csrf.content : '',
          'Accept': 'application/json'
        }
      }).then(function (response) {
        if (!response.ok) { throw new Error('generate failed'); }
        return response.json();
      }).then(function (data) {
        if (field && data.token) { field.value = data.token; }
        ['settings_mcp_enabled', 'settings_mcp_chat_enabled'].forEach(function (id) {
          var box = document.getElementById(id);
          if (box) { box.checked = true; }
        });
        if (status) {
          status.textContent = button.getAttribute('data-message') || '';
          status.classList.remove('sensei-mcp-token-failed');
        }
        button.disabled = false;
      }).catch(function () {
        if (status) {
          status.textContent = button.getAttribute('data-failed') || '';
          status.classList.add('sensei-mcp-token-failed');
        }
        button.disabled = false;
      });
    });
  }

  ready(function () {
    initBulk();
    initAutoSubmit();
    initLongText();
    initModeRow();
    initProtocolFields();
    initMcpGenerate();
    initChatStream();
  });
})();
