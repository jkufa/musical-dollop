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
                a:is([data-ring], [tabindex='-1']):focus-visible { outline: none !important; }
                [data-spill] { outline: 1px solid transparent !important; }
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
          const union = (a, b) => ({
            left: Math.min(a.left, b.left), top: Math.min(a.top, b.top),
            right: Math.max(a.right, b.right), bottom: Math.max(a.bottom, b.bottom)
          });
          const contains = (outer, box) => outer.left <= box.left && outer.top <= box.top &&
            outer.right >= box.right && outer.bottom >= box.bottom;
          const intersection = (a, b) => ({
            left: Math.max(a.left, b.left), top: Math.max(a.top, b.top),
            right: Math.min(a.right, b.right), bottom: Math.min(a.bottom, b.bottom)
          });
          const crop = element => {
            const {overflowX, overflowY, display} = getComputedStyle(element);
            const x = overflowX !== 'visible', y = overflowY !== 'visible';
            if ((!x && !y) || display === 'inline' || display === 'contents') return;
            const box = element.getBoundingClientRect();
            const left = box.left + element.clientLeft, top = box.top + element.clientTop;
            return {
              both: x && y,
              left: x ? left : -Infinity, right: x ? left + element.clientWidth : Infinity,
              top: y ? top : -Infinity, bottom: y ? top + element.clientHeight : Infinity
            };
          };
          const fragments = element => {
            const boxes = [...element.getClientRects()];
            if (!element.childElementCount) return boxes;
            const area = crop(element);
            if (area?.both) return boxes;
            const children = [...element.children].flatMap(fragments);
            return boxes.concat(area ? children.map(child => intersection(child, area)) : children);
          };
          // Bound the shapes to draw. A link with more separate pieces gets one ring around all of them.
          const boxesOf = link => {
            const inline = getComputedStyle(link).display === 'inline';
            const all = (inline ? fragments(link) : [...link.getClientRects()])
              .filter(box => box.right > box.left && box.bottom > box.top);
            const boxes = [];
            for (const box of all) {
              if (!boxes.some(outer => contains(outer, box))) boxes.push(box);
              if (boxes.length > \(LinkRing.mostShapes)) return [all.reduce(union)];
            }
            return boxes;
          };
          const paintedArea = link => {
            let area = {left: 0, top: 0, right: innerWidth, bottom: innerHeight};
            for (let parent = link.parentElement; parent !== document.body; parent = parent.parentElement) {
              const limit = crop(parent);
              if (limit) area = intersection(area, limit);
            }
            return area;
          };
          document.addEventListener('focusin', event => {
            if (!event.target.matches('a[href]')) return;
            const boxes = boxesOf(event.target);
            if (!boxes.length) return;
            const visible = intersection(boxes.reduce(union), paintedArea(event.target));
            if (visible.bottom <= visible.top) return;
            const top = visible.top - \(LinkRing.margin), bottom = visible.bottom + \(LinkRing.margin);
            send({reveal: top, extent: Math.ceil(bottom - top)});
          });
          // WebKit can’t paint a focus ring past the edge of the message or a scrolling table.
          // When it would lose a side, hide that ring and have LinkRing draw all of it.
          let ringed, sentRing = '[[],0]';
          const updateRing = () => {
            const active = document.activeElement;
            const shown = active?.matches('a[href]:focus-visible') && active.tabIndex >= 0 &&
              active.checkVisibility({visibilityProperty: true, opacityProperty: true});
            const link = shown ? active : undefined;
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
              const {left, top, right, bottom} = intersection(box, area);
              return [left, top, right - left, bottom - top];
            }).filter(([, , width, height]) => width > 0 && height > 0);
            const radius = clipped ? parseFloat(getComputedStyle(link).borderTopLeftRadius) : 0;
            const layout = JSON.stringify([ring, radius]);
            if (layout !== sentRing) send({ring, radius});
            sentRing = layout;
          };
          window.updateRing = updateRing;
          for (const change of ['focus', 'blur', 'scroll', 'load']) {
            document.addEventListener(change, updateRing, true);
          }
          window.addEventListener('resize', updateRing);
          matchMedia('(prefers-color-scheme: dark)').addEventListener('change', updateRing);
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
          // Make room for labels below their line box. Fit our table scrollers before
          // measuring the outer column, so it sees the final height of each table.
          const tables = [...content.querySelectorAll('delight-table')];
          const expanded = new Set();
          const heightForLinks = region => {
            if (region.scrollHeight <= region.clientHeight) return 0;
            const top = region.getBoundingClientRect().top - region.scrollTop;
            const edge = top + region.clientHeight;
            let bottom = edge;
            for (const link of region.querySelectorAll('a[href]')) {
              if (!link.checkVisibility({visibilityProperty: true, opacityProperty: true})) continue;
              let bounds = {top: -Infinity, bottom: Infinity, left: -Infinity, right: Infinity};
              for (let parent = link.parentElement; parent !== region; parent = parent.parentElement) {
                const area = crop(parent);
                if (area) bounds = intersection(bounds, area);
              }
              for (const box of boxesOf(link)) {
                const label = intersection(box, bounds);
                // Keep a large empty gap on the scroller. Tab reveals those links.
                if (label.top <= edge + innerWidth && label.left < label.right && label.top < label.bottom) {
                  bottom = Math.max(bottom, label.bottom);
                }
              }
            }
            if (bottom <= edge) return 0;
            const bar = region.offsetHeight - region.clientHeight;
            return Math.min(region.scrollHeight, Math.ceil(bottom - top)) + bar;
          };
          const fit = regions => {
            const heights = regions.map(heightForLinks);
            regions.forEach((region, i) => {
              if (!heights[i]) return;
              region.style.minHeight = heights[i] + 'px';
              expanded.add(region);
            });
          };
          let previous;
          const measure = () => {
            for (const region of expanded) region.style.minHeight = '';
            expanded.clear();
            if (document.links.length) {
              fit(tables);
              fit([content]);
            }
            const box = content.getBoundingClientRect();
            const height = Math.ceil(box.height);
            const tops = landmarks.map(element => element.getBoundingClientRect().top - box.top);
            const layout = [box.width, height, ...tops].join();
            if (layout !== previous) send({height, tops});
            previous = layout;
            updateRing();
          };
          // An image or a width change can push a link past its box without resizing the message.
          let pending = false;
          const recheck = event => {
            if (pending || !document.links.length || (event.type === 'resize' && !window.hasOneAxisClip)) return;
            pending = true;
            setTimeout(() => {
              pending = false;
              previous = undefined;
              measure();
            }, 0);
          };
          document.addEventListener('load', recheck, true);
          window.addEventListener('resize', recheck);
          matchMedia('(prefers-color-scheme: dark)').addEventListener('change', recheck);
          new ResizeObserver(measure).observe(content);
          measure();
        })();
        """
}
