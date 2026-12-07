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

  ready(function () {
    initBulk();
    initAutoSubmit();
    initLongText();
    initModeRow();
  });
})();
