const ticket = new URLSearchParams(location.hash.slice(1)).get('ticket')
history.replaceState(null, '', location.pathname)
window.opener?.postMessage({ type: 'moxton-social', ticket }, location.origin)
window.close()
