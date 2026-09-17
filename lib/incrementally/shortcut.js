(() => {
  if (window.incrementallyShortcut) return

  const { key, url } = document.currentScript.dataset
  const mac = /Mac/.test(navigator.platform)
  let pending = false

  window.incrementallyShortcut = true
  window.addEventListener('keydown', async event => {
    if (pending || event.defaultPrevented || event.repeat || event.isComposing) return
    if (event.code !== key || !event.shiftKey || event.altKey) return
    if (event.metaKey !== mac || event.ctrlKey === mac) return

    const target = event.composedPath()[0]
    if (target.isContentEditable || target.closest?.('input, textarea, select, [role="textbox"]')) return

    event.preventDefault()
    pending = true
    try {
      const response = await fetch(url, {
        method: 'POST',
        mode: 'same-origin',
        headers: { 'X-Incrementally': 'reload' }
      })
      if (response.status === 204) window.location.reload()
    } finally {
      pending = false
    }
  })
})()
