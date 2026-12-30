// Keep only the referring site and the public page path, never a query or fragment.
window.cleanAnalytics = function (type, payload) {
  if (type !== 'event' || !location.pathname.startsWith('/AppPublisher/')) return false
  const referrer = payload.referrer ? new URL(payload.referrer, location.origin).origin : ''
  return { ...payload, referrer, url: location.pathname }
}
