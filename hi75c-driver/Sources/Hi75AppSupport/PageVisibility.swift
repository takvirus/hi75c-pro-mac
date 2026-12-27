/// Lets the app tell the page that nobody can see it (see `PageActivity`). With this script
/// `document.hidden` is true when WebKit says so, and also when the app does.
public enum PageVisibility: String, CaseIterable, Sendable {
    case followWebKit
    case paused
    /// For checks, which must work with the display asleep.
    case alwaysVisible

    /// Changes the mode in a page that has the script.
    public var command: String { "window.__hi75Visibility?.set('\(rawValue)')" }

    /// To run before any script of the page.
    public var script: String {
        """
        (() => {
          const own = (name) => Object.getOwnPropertyDescriptor(Document.prototype, name).get;
          const webKitHidden = own('hidden');
          let mode = '\(rawValue)';
          const isHidden = () => mode === 'paused' || (mode === 'followWebKit' && webKitHidden.call(document));
          Object.defineProperty(document, 'hidden', { get: isHidden });
          Object.defineProperty(document, 'visibilityState', { get: () => (isHidden() ? 'hidden' : 'visible') });
          let last = isHidden();
          // Registered first: drops the events that change nothing for the page.
          document.addEventListener('visibilitychange', (event) => {
            if (isHidden() === last) event.stopImmediatePropagation();
            last = isHidden();
          }, true);
          Object.defineProperty(window, '__hi75Visibility', { value: Object.freeze({
            set(next) {
              mode = next;
              if (isHidden() !== last) document.dispatchEvent(new Event('visibilitychange'));
            },
            webKitHidden: () => webKitHidden.call(document),
          }) });
        })();
        """
    }
}
