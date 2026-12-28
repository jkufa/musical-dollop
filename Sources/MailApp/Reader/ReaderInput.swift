import MailCore

nonisolated enum ImageMode: String, CaseIterable, Sendable {
    case ask, never, background
}

nonisolated struct ReaderPage: Sendable {
    let html: ReaderHTML
    let trackers: Set<Int>
    let text: String
}

nonisolated struct ReaderInput: Equatable {
    let message: MailMessage
    let markup: String
    let fontSize: Double
    var access = ImageMode.ask

    @concurrent
    func prepare(generation: String) async -> ReaderPage? {
        guard !Task.isCancelled, let html = ReaderHTML.prepare(markup, forDisplay: true), !Task.isCancelled else {
            return nil
        }
        let page = """
            <!doctype html>
            <html>
            <head>
              <meta charset="utf-8">
              <meta http-equiv="Content-Security-Policy"
                content="default-src 'none'; style-src 'unsafe-inline'; img-src delight-image:;
                  base-uri 'none'; form-action 'none'">
              <meta http-equiv="x-dns-prefetch-control" content="off">
              <meta name="referrer" content="no-referrer">
              <style>
                :root {
                  color-scheme: light dark;
                  background: Canvas; color: CanvasText;
                }
                html, body { margin: 0 !important; padding: 0 !important; overflow: hidden !important; }
                body { font: \(fontSize)px/1.55 -apple-system, sans-serif; overflow-wrap: anywhere; }
                body > delight-body {
                  display: flow-root !important; width: 100% !important; height: auto !important;
                  min-height: 1lh;
                  margin: 0 !important; padding: 0 !important; overflow-x: auto !important;
                }
                delight-html, delight-message { display: block; }
                img { max-width: 100% !important; object-fit: contain; }
                :is(td, th) img { max-width: 100vw !important; }
                table { max-width: 100%; }
                delight-table { display: block; overflow-x: auto; }
                pre { white-space: pre-wrap; }
                a[data-ring]:focus-visible { outline: none !important; }
              </style>
            </head>
            <body data-generation="\(generation)"><delight-body>\(html.markup)</delight-body></body>
            </html>
            """
        return ReaderPage(html: html, trackers: ImagePolicy.trackers(in: html), text: page)
    }

    static let observer = """
        (() => {
          const generation = document.body.dataset.generation;
          const content = document.body.firstElementChild;
          const send = values => window.webkit.messageHandlers.reader.postMessage({generation, ...values});
          for (const table of content.querySelectorAll('table')) {
            if (table.parentElement.closest('table')) continue;
            const region = document.createElement('delight-table');
            table.replaceWith(region);
            region.append(table);
          }
          for (const link of document.links) {
            link.title = link.href;
            link.rel = 'noreferrer noopener';
          }
          const boxesOf = link => {
            const inline = getComputedStyle(link).display === 'inline';
            return [link, ...(inline ? link.querySelectorAll('*') : [])]
              .flatMap(element => [...element.getClientRects()])
              .filter(box => box.width > 0 && box.height > 0);
          };
          document.addEventListener('focusin', event => {
            if (!event.target.matches('a[href]')) return;
            const boxes = boxesOf(event.target);
            if (!boxes.length) return;
            const top = Math.min(...boxes.map(box => box.top));
            const bottom = Math.max(...boxes.map(box => box.bottom));
            send({reveal: top - \(LinkRing.margin), extent: Math.ceil(bottom - top) + \(2 * LinkRing.margin)});
          });
          const paintedArea = link => {
            const area = {left: 0, top: 0, right: innerWidth, bottom: innerHeight};
            for (let parent = link.parentElement; parent !== document.body; parent = parent.parentElement) {
              const {overflow, display} = getComputedStyle(parent);
              if (overflow === 'visible' || display === 'inline' || display === 'contents') continue;
              const box = parent.getBoundingClientRect();
              const left = box.left + parent.clientLeft, top = box.top + parent.clientTop;
              area.left = Math.max(area.left, left);
              area.top = Math.max(area.top, top);
              area.right = Math.min(area.right, left + parent.clientWidth);
              area.bottom = Math.min(area.bottom, top + parent.clientHeight);
            }
            return area;
          };
          // WebKit can’t paint a focus ring past the edge of the message or a scrolling table.
          // When it would lose a side, hide that ring and have LinkRing draw all of it.
          let ringed, sentRing = '[[],0]';
          const updateRing = () => {
            const active = document.activeElement;
            const link = active?.matches('a[href]:focus-visible') ? active : undefined;
            const area = link && paintedArea(link);
            const boxes = link ? boxesOf(link) : [];
            const reach = \(LinkRing.reach);
            const clipped = boxes.some(box =>
              box.left - reach < area.left || box.right + reach > area.right ||
              box.top - reach < area.top || box.bottom + reach > area.bottom);
            const next = clipped ? link : undefined;
            if (next !== ringed) {
              ringed?.removeAttribute('data-ring');
              next?.setAttribute('data-ring', '');
              ringed = next;
            }
            const ring = !clipped ? [] : boxes.map(box => {
              const left = Math.max(box.left, area.left), top = Math.max(box.top, area.top);
              return [left, top, Math.min(box.right, area.right) - left, Math.min(box.bottom, area.bottom) - top];
            }).filter(([, , width, height]) => width > 0 && height > 0);
            const radius = clipped ? parseFloat(getComputedStyle(link).borderTopLeftRadius) : 0;
            const layout = JSON.stringify([ring, radius]);
            if (layout !== sentRing) send({ring, radius});
            sentRing = layout;
          };
          for (const change of ['focus', 'blur', 'scroll', 'load']) {
            document.addEventListener(change, updateRing, true);
          }
          window.addEventListener('resize', updateRing);
          document.addEventListener('click', event => {
            const link = event.target.closest('a[href^="#"]');
            if (!link) return;
            event.preventDefault();
            let name = link.hash.slice(1);
            try { name = decodeURIComponent(name); } catch { return; }
            const target = document.getElementById(name);
            if (event.isTrusted && (target || !name)) send({reveal: target?.getBoundingClientRect().top ?? 0});
          });
          window.showImages = (id, indices) => {
            if (generation !== id) return;
            const available = new Set(indices.map(String));
            for (const image of content.querySelectorAll('img[data-image]:not([src])')) {
              const key = image.dataset.image;
              if (available.has(key)) image.src = 'delight-image://asset/' + generation + '/' + key;
            }
          };
          const elements = [...content.querySelectorAll('*')];
          const interval = Math.ceil(elements.length / \(Landmarks.limit));
          const landmarks = elements.filter((_, index) => index % interval === 0);
          let previous;
          const measure = () => {
            const box = content.getBoundingClientRect();
            const height = Math.ceil(box.height);
            const tops = landmarks.map(element => element.getBoundingClientRect().top - box.top);
            const layout = [box.width, height, ...tops].join();
            if (layout !== previous) send({height, tops});
            previous = layout;
            updateRing();
          };
          new ResizeObserver(measure).observe(content);
          measure();
        })();
        """
}
