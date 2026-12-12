/*
 * Upload Blocker (Managed)
 * Runs in the page's main world at document_start, in every frame.
 * Blocks: file drag-and-drop, file paste, <input type=file> clicks and the
 * File System Access API. Browser policy already removes the file picker;
 * this closes the drag-and-drop hole that policy does not cover.
 */
(function () {
  'use strict';

  var BLOCK_MESSAGE = 'Blocked by company policy: file uploads are disabled on this computer.';

  function stopEvent(event) {
    event.preventDefault();
    event.stopImmediatePropagation();
    event.stopPropagation();
  }

  function transferHasFiles(transfer) {
    if (!transfer) { return false; }
    var types = transfer.types;
    if (types) {
      for (var i = 0; i < types.length; i++) {
        if (types[i] === 'Files') { return true; }
      }
    }
    return !!(transfer.files && transfer.files.length > 0);
  }

  // 1. Drag-and-drop of files from Explorer or another window.
  //    Non-file drags (text, kanban drags inside a web app) stay untouched.
  window.addEventListener('drop', function (event) {
    if (transferHasFiles(event.dataTransfer)) { stopEvent(event); }
  }, true);

  window.addEventListener('dragover', function (event) {
    if (transferHasFiles(event.dataTransfer)) {
      event.dataTransfer.dropEffect = 'none';
    }
  }, true);

  // 2. File pickers opened by clicking a file input, including programmatic .click().
  document.addEventListener('click', function (event) {
    var target = event.target;
    if (target && target.closest && target.closest('input[type="file"]')) {
      stopEvent(event);
    }
  }, true);

  // 3. File System Access API.
  function deny() {
    return Promise.reject(new DOMException(BLOCK_MESSAGE, 'NotAllowedError'));
  }
  ['showOpenFilePicker', 'showSaveFilePicker', 'showDirectoryPicker'].forEach(function (name) {
    try {
      Object.defineProperty(window, name, { value: deny, configurable: false, writable: false });
    } catch (e) { /* already locked or not present */ }
  });

  // 4. Files pasted from the clipboard.
  window.addEventListener('paste', function (event) {
    if (event.clipboardData && event.clipboardData.files && event.clipboardData.files.length > 0) {
      stopEvent(event);
    }
  }, true);

  // 5. Disable file inputs that already exist and any that the page adds later.
  function disableFileInputs(root) {
    try {
      if (!root || !root.querySelectorAll) { return; }
      root.querySelectorAll('input[type="file"]').forEach(function (input) {
        input.disabled = true;
        input.setAttribute('aria-disabled', 'true');
      });
    } catch (e) { /* never break the page */ }
  }

  disableFileInputs(document);

  try {
    var observer = new MutationObserver(function (records) {
      for (var i = 0; i < records.length; i++) {
        var added = records[i].addedNodes;
        for (var j = 0; j < added.length; j++) {
          var node = added[j];
          if (node.nodeType !== Node.ELEMENT_NODE) { continue; }
          if (node.matches && node.matches('input[type="file"]')) { node.disabled = true; }
          disableFileInputs(node);
        }
      }
    });
    document.addEventListener('DOMContentLoaded', function () {
      disableFileInputs(document);
      if (document.documentElement) {
        observer.observe(document.documentElement, { childList: true, subtree: true });
      }
    });
  } catch (e) { /* MutationObserver unavailable: earlier hooks still apply */ }
})();
