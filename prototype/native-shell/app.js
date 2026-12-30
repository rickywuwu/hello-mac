const toolbar = document.querySelector('#selectionToolbar');
const editor = document.querySelector('#editor');
const windowRoot = document.querySelector('#window');

function showSelectionToolbar() {
  const selection = window.getSelection();
  if (!selection || selection.rangeCount === 0 || selection.isCollapsed || !editor.contains(selection.anchorNode)) {
    toolbar.hidden = true;
    return;
  }

  const rect = selection.getRangeAt(0).getBoundingClientRect();
  if (!rect.width && !rect.height) {
    toolbar.hidden = true;
    return;
  }

  toolbar.hidden = false;
  const toolbarRect = toolbar.getBoundingClientRect();
  const left = Math.min(Math.max(12, rect.left + rect.width / 2 - toolbarRect.width / 2), window.innerWidth - toolbarRect.width - 12);
  const above = rect.top - toolbarRect.height - 10;
  const top = above >= 12 ? above : Math.min(window.innerHeight - toolbarRect.height - 12, rect.bottom + 10);
  toolbar.style.left = `${left}px`;
  toolbar.style.top = `${top}px`;
}

document.addEventListener('selectionchange', showSelectionToolbar);
document.addEventListener('scroll', showSelectionToolbar, true);

document.querySelector('[data-action="collapse"]').addEventListener('click', () => {
  windowRoot.classList.toggle('is-sidebar-collapsed');
});

document.querySelector('[data-action="theme"]').addEventListener('click', () => {
  document.documentElement.dataset.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark';
});

document.querySelectorAll('.selection-toolbar button').forEach((button) => {
  button.addEventListener('mousedown', (event) => event.preventDefault());
  button.addEventListener('click', () => {
    const command = button.getAttribute('aria-label');
    if (command === '加粗') document.execCommand('bold');
    if (command === '斜体') document.execCommand('italic');
    if (command === '无序列表') document.execCommand('insertUnorderedList');
    if (command === '有序列表') document.execCommand('insertOrderedList');
  });
});

const savedTheme = window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
document.documentElement.dataset.theme = savedTheme;

windowRoot.addEventListener('keydown', (event) => {
  if (event.key === 'Escape') toolbar.hidden = true;
});
