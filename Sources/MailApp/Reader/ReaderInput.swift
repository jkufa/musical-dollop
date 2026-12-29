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
                  min-height: round(down, 1lh, 1px);
                  margin: 0 !important; padding: 0 !important; overflow-x: auto !important;
                }
                delight-html, delight-message { display: block; }
                img { max-width: 100% !important; object-fit: contain; }
                :is(td, th) img { max-width: 100vw !important; }
                table { max-width: 100%; }
                delight-table { display: block; overflow-x: auto; }
                pre { white-space: pre-wrap; }
                /* Any color from the sender wins over this one. The script below records the ink. */
                :where(:any-link:not(:active)) { color: var(--ink, -webkit-link); }
                :where(table, thead, tbody, tfoot, tr, td, th):where([bgcolor]) { --ink: var(--bgcolor-ink); }
                :where(mark) { --ink: #00e; }
                a:is([data-ring], [tabindex='-1']):focus-visible { outline: none !important; }
                a[data-uncovered], a[data-uncovered] * { pointer-events: none !important; }
                [data-spill] { outline: 1px solid transparent !important; }
              </style>
            </head>
            <body data-generation="\(generation)" data-canvas="\(html.followsAppearance ? "system" : "light")">
            <delight-body>\(html.markup)</delight-body></body>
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
          // Find how far each edge of an element is from the fill inside it. A fill can stop at the border, the padding
          // or the text in each background layer. The color belongs to the last layer.
          const paintOf = element => {
            const style = getComputedStyle(element);
            const isClear = color => /^rgba.*, 0\\)$/.test(color);
            const border = side => parseFloat(style[`border${side}Width`]);
            const hasBorder = side => border(side) > 0 && !isClear(style[`border${side}Color`]);
            // WebKit rounds lengths down to 1/64 of a pixel.
            const content = side => Math.floor(64 * (border(side) + parseFloat(style[`padding${side}`]))) / 64;
            const edge = (clip, side) => clip === 'border-box' ? 0 :
              clip === 'padding-box' ? border(side) : content(side);
            const layer = (value, i) => {
              const values = value.split(', ');
              return values[i % values.length];
            };
            // A nonrepeating gradient can be a thin stripe behind the words, well inside the clip.
            const stripe = i => {
              const repeat = layer(style.backgroundRepeat, i);
              if (repeat !== 'repeat-x' && !repeat.endsWith('no-repeat')) return;
              const height = layer(style.backgroundSize, i).split(' ')[1];
              const position = layer(style.backgroundPositionY, i);
              if (!height || ![height, position].every(value => value.endsWith('%') || value.endsWith('px'))) return;
              const origin = layer(style.backgroundOrigin, i);
              const top = edge(origin, 'Top'), bottom = edge(origin, 'Bottom');
              const length = (value, span) => parseFloat(value) * (value.endsWith('%') ? span / 100 : 1);
              return (side, box) => {
                const available = box.height - top - bottom;
                const space = available - length(height, available);
                const offset = length(position, space);
                return side === 'Top' ? top + offset : bottom + space - offset;
              };
            };
            const images = style.backgroundImage.split(/, (?=none|[a-z-]+-gradient)/);
            const fills = images.flatMap((image, i) => {
              const clip = layer(style.backgroundClip, i);
              if (i === images.length - 1 && !isClear(style.backgroundColor)) return [{clip}];
              return image === 'none' ? [] : [{clip, stripe: stripe(i)}];
            });
            if (element.localName === 'img') fills.push({clip: 'content-box'});
            const inset = (side, box) => Math.min(...fills.map(({clip, stripe}) => {
              const limit = edge(clip, side);
              return stripe && (side === 'Top' || side === 'Bottom') ? Math.max(limit, stripe(side, box)) : limit;
            }));
            return {border, hasBorder, inset, content, isFilled: fills.length > 0};
          };
          // Return the parts of an element that the sender painted, apart from its text.
          window.paintedBoxes = element => {
            const boxes = [...element.getClientRects()];
            const {border, hasBorder, inset, isFilled} = paintOf(element);
            const all = {left: -Infinity, top: -Infinity, right: Infinity, bottom: Infinity};
            return boxes.flatMap(box => [
              [isFilled, {
                left: box.left + inset('Left', box), top: box.top + inset('Top', box),
                right: box.right - inset('Right', box), bottom: box.bottom - inset('Bottom', box)
              }],
              [hasBorder('Left'), {...all, right: box.left + border('Left')}],
              [hasBorder('Top'), {...all, bottom: box.top + border('Top')}],
              [hasBorder('Right'), {...all, left: box.right - border('Right')}],
              [hasBorder('Bottom'), {...all, top: box.bottom - border('Bottom')}]
            ].filter(([isPainted]) => isPainted).map(([, part]) => intersection(box, part)));
          };
          // Lines make no room for the vertical padding of inline text, so it can reach over the text above and below.
          // Find the padding on each side that the sender left unpainted.
          const emptyPadding = element => {
            const {display, paddingTop, paddingBottom, borderTopWidth, borderBottomWidth} = getComputedStyle(element);
            if (display !== 'inline' || element.localName === 'img') return;
            if (![paddingTop, paddingBottom, borderTopWidth, borderBottomWidth].some(parseFloat)) return;
            const {hasBorder, inset, content} = paintOf(element);
            if (hasBorder('Left') || hasBorder('Right')) return;
            const box = element.getClientRects()[0];
            if (!box) return;
            const clear = side => hasBorder(side) ? 0 : Math.min(content(side), inset(side, box));
            const top = clear('Top'), bottom = clear('Bottom');
            const fillsPadding = top < content('Top') || bottom < content('Bottom');
            return top || bottom ? {top, bottom, fillsPadding} : undefined;
          };
          const cornerRadius = link => {
            const radius = parseFloat(getComputedStyle(link).borderTopLeftRadius);
            const padding = emptyPadding(link);
            if (!padding) return radius;
            return padding.fillsPadding ? Math.max(0, radius - Math.max(padding.top, padding.bottom)) : 0;
          };
          const trimmed = (element, boxes) => {
            const padding = boxes.length ? emptyPadding(element) : undefined;
            return !padding ? boxes : boxes.map(box => ({
              left: box.left, right: box.right, top: box.top + padding.top, bottom: box.bottom - padding.bottom,
              padded: box
            }));
          };
          const fragments = (element, trims) => {
            const all = [...element.getClientRects()];
            const boxes = trims ? trimmed(element, all) : all;
            if (!element.childElementCount) return boxes;
            const area = crop(element);
            if (area?.both) return boxes;
            const children = [...element.children].flatMap(child => fragments(child, trims));
            return boxes.concat(!area ? children : children.map(child => ({
              ...intersection(child, area), padded: child.padded && intersection(child.padded, area)
            })));
          };
          const isInline = link => getComputedStyle(link).display === 'inline';
          const hasArea = box => box.right > box.left && box.bottom > box.top;
          // Bound the shapes to draw. A link with more separate pieces gets one ring around all of them.
          const merged = pieces => {
            const all = pieces.filter(hasArea);
            const boxes = [];
            for (const box of all) {
              if (!boxes.some(outer => contains(outer, box))) boxes.push(box);
              if (boxes.length > \(LinkRing.mostShapes)) return [all.reduce(union)];
            }
            return boxes;
          };
          const boxesOf = link => merged(isInline(link) ? fragments(link, false) : [...link.getClientRects()]);
          const paintedArea = link => {
            let area = {left: 0, top: 0, right: innerWidth, bottom: innerHeight};
            for (let parent = link.parentElement; parent !== document.body; parent = parent.parentElement) {
              const limit = crop(parent);
              if (limit) area = intersection(area, limit);
            }
            return area;
          };
          // Keep the ring beside the text, or around the padding while the text is scrolled out of view.
          const ringOf = (link, area) => {
            const pieces = isInline(link) ? fragments(link, true) : [];
            const boxes = merged(pieces);
            if (!boxes.some(box => hasArea(intersection(box, area)))) return {boxes: boxesOf(link), isTrimmed: false};
            const isTrimmed = pieces.some(({padded}) =>
              padded && hasArea(padded) && !boxes.some(box => contains(box, padded)));
            return {boxes, isTrimmed};
          };
          const boxesOfText = (text, start = 0, end = text.length) => {
            const range = new Range();
            range.setStart(text, start);
            range.setEnd(text, end);
            return range.toString().trim() ? [...range.getClientRects()].filter(hasArea) : [];
          };
          // Accents can fill the top of a line or rise past it, so measure what the text paints.
          const ruler = document.createElement('canvas').getContext('2d');
          const measureLetters = (text, letters) => {
            const {font, textTransform} = getComputedStyle(text.parentElement);
            ruler.font = font;
            return ruler.measureText(textTransform === 'none' ? letters : letters + letters.toUpperCase());
          };
          const lettersOf = (line, size) => {
            const isSameFont = Math.abs(size.fontBoundingBoxAscent + size.fontBoundingBoxDescent - line.height) <= 1;
            if (!isSameFont) return {top: line.top, bottom: line.bottom};
            const baseline = line.top + size.fontBoundingBoxAscent;
            // Smoothing can color the row of pixels above a letter.
            const top = baseline - size.actualBoundingBoxAscent - 0.5;
            return {top, bottom: baseline + size.actualBoundingBoxDescent};
          };
          const labelOf = (link, box) => {
            const nodes = document.createTreeWalker(link, NodeFilter.SHOW_TEXT), labels = [];
            const add = (node, pieces) => {
              // A thumbnail may show only a small crop of the original photo.
              for (let parent = node.parentElement; parent !== link; parent = parent.parentElement) {
                const clip = crop(parent);
                if (clip) pieces = pieces.map(part => intersection(part, clip)).filter(hasArea);
              }
              for (const part of pieces) labels.push(part);
            };
            while (nodes.nextNode()) {
              const text = nodes.currentNode;
              let size;
              add(text, boxesOfText(text).map(line => {
                if (line.top > box.top + line.height && line.bottom < box.bottom - line.height) return line;
                size ??= measureLetters(text, text.data);
                const letters = lettersOf(line, size);
                return {left: line.left, right: line.right,
                  top: Math.min(line.top, letters.top), bottom: Math.max(line.bottom, letters.bottom)};
              }));
            }
            for (const image of link.querySelectorAll('img')) add(image, window.paintedBoxes(image));
            return labels;
          };
          // Find text along one side of a box without going through the rest of the message.
          const textBeside = (link, box, y) => {
            const reach = \(LinkRing.reach + LinkRing.clearance), width = box.right - box.left;
            const count = Math.min(64, Math.ceil(width / 8));
            return Array.from({length: count + 1}, (_, i) => box.left + width * i / count).flatMap(x => {
              const {startContainer: text, startOffset: at} = document.caretRangeFromPoint(x, y) ?? {};
              if (text?.nodeType !== Node.TEXT_NODE || link.contains(text)) return [];
              const lines = boxesOfText(text, Math.max(0, at - 1), Math.min(text.length, at + 1));
              if (!lines.length) return [];
              const size = measureLetters(text, text.data.slice(Math.max(0, at - 8), at + 8));
              return lines.map(line => ({line, letters: lettersOf(line, size)}));
            }).filter(({line}) => line.left < box.right + reach && line.right > box.left - reach);
          };
          // Lines can sit closer to a link than its ring reaches. Move the top or bottom of the ring in,
          // over a button’s padding or the gap around words, until it stands clear of them or meets the label.
          const fittedRing = (link, box, corner) => {
            const reach = \(LinkRing.reach), clear = reach + \(LinkRing.clearance), gap = \(LinkRing.gap);
            // Empty padding can lie over the lines beside the words. Look for text under it.
            link.toggleAttribute('data-uncovered', Boolean(box.padded));
            // Leave out lines that run over the button itself.
            const above = textBeside(link, box, box.top - clear)
              .filter(({line}) => line.bottom < box.top + line.height / 4)
              .map(({line, letters}) => Math.max(line.bottom, letters.bottom));
            const below = textBeside(link, box, box.bottom + clear)
              .filter(({line}) => line.top > box.bottom - line.height / 4).map(({letters}) => letters.top);
            link.removeAttribute('data-uncovered');
            const needs = [Math.max(...above) + clear - box.top, box.bottom + clear - Math.min(...below)];
            if (needs.every(need => need <= 0)) return {top: 0, bottom: 0, corner, usesPadding: false};
            const label = labelOf(link, box).filter(part => part.top < box.bottom && part.bottom > box.top);
            const least = (most, values) => values.reduce((a, b) => Math.min(a, b), most);
            const middle = (box.bottom - box.top) / 2;
            const padding = [least(middle, label.map(part => part.top - box.top)),
              least(middle, label.map(part => box.bottom - part.bottom))];
            const scale = devicePixelRatio;
            const [top, bottom] = [box.top, -box.bottom].map((edge, i) => needs[i] <= 0 ? 0 :
              Math.max(0, Math.min(Math.ceil((edge + Math.min(needs[i], reach)) * scale),
                Math.floor((edge + padding[i] + gap) * scale)) / scale - edge));
            // Words and images fill their boxes, so WebKit can keep drawing their rings.
            const usesPadding = [top, bottom].some((inset, i) => inset > 0 && padding[i] > 0);
            // Moving a side brings its round corners closer to the label. Square them until they clear it.
            const corners = label.flatMap(part => [part.left - box.left, box.right - part.right].flatMap(across =>
              [part.top - box.top - top, box.bottom - part.bottom - bottom].map(down => {
                const [x, y] = [across, down].map(distance => Math.max(0, distance + gap));
                return x + y + Math.sqrt(2 * x * y);
              })));
            return {top, bottom, corner: least(corner, corners), usesPadding};
          };
          document.addEventListener('focusin', event => {
            if (!event.target.matches('a[href]')) return;
            // WebKit scrolls a table sideways to the link after this event.
            const area = {...paintedArea(event.target), left: -Infinity, right: Infinity};
            const {boxes} = ringOf(event.target, area);
            if (!boxes.length) return;
            const visible = intersection(boxes.reduce(union), area);
            if (visible.bottom <= visible.top) return;
            const top = visible.top - \(LinkRing.margin), bottom = visible.bottom + \(LinkRing.margin);
            send({reveal: top, extent: Math.ceil(bottom - top)});
          });
          // WebKit can’t paint a focus ring past the edge of the message or a scrolling table.
          // It also follows empty padding across nearby text. Hide that ring and have LinkRing draw all of it.
          let ringed, sentRing = '[]';
          const updateRing = () => {
            const active = document.activeElement;
            const shown = active?.matches('a[href]:focus-visible') && active.tabIndex >= 0 &&
              active.checkVisibility({visibilityProperty: true, opacityProperty: true});
            const link = shown ? active : undefined;
            const area = link && paintedArea(link);
            const {boxes, isTrimmed} = link ? ringOf(link, area) : {boxes: []};
            const reach = \(LinkRing.reach);
            const visible = boxes.map(box => ({...intersection(box, area), padded: box.padded}));
            const radius = link ? cornerRadius(link) : 0;
            const corner = radius && radius + \(LinkRing.gap);
            // A link in more pieces is text that wraps.
            const fits = visible.map(box =>
              boxes.length > 4 || !hasArea(box) ? {top: 0, bottom: 0, corner} : fittedRing(link, box, corner));
            const isReplaced = isTrimmed || fits.some(({usesPadding}) => usesPadding) || boxes.some(box =>
              box.left - reach < area.left || box.right + reach > area.right ||
              box.top - reach < area.top || box.bottom + reach > area.bottom);
            const next = isReplaced ? link : undefined;
            if (next !== ringed) {
              ringed?.removeAttribute('data-ring');
              next?.setAttribute('data-ring', '');
              ringed = next;
            }
            const ring = !isReplaced ? [] : visible.map(({left, top, right, bottom}, i) =>
              [left, top, right - left, bottom - top, fits[i].top, fits[i].bottom, fits[i].corner]
            ).filter(([, , width, height]) => width > 0 && height > 0);
            const layout = JSON.stringify(ring);
            if (layout !== sentRing) send({ring});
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
          // A light message has a visible edge in a dark window. Find the sides where the sender left no room between
          // that edge and the words. Shapes can reach the sides, like a banner. They need room at the top or bottom
          // when they stop short of the sides, or when the sides get room too.
          const channels = color => color.match(/[0-9.]+/g).map(Number);
          const mix = (color, backing, alpha) => alpha === 1 ? color : color && backing &&
            color.map((level, i) => Math.round(backing[i] + (level - backing[i]) * alpha));
          const blend = (color, backing) => {
            const [red, green, blue, alpha = 1] = channels(color);
            return mix([red, green, blue], backing, alpha);
          };
          const isLight = ([red, green, blue]) => 0.2126 * red + 0.7152 * green + 0.0722 * blue >= 128;
          const crowdedEdges = page => {
            const near = \(PageEdges.nearest);
            const crowds = {
              sides: box => box.left < page.left + near || box.right > page.right - near,
              top: box => box.top < page.top + near,
              bottom: box => box.bottom > page.bottom - near
            };
            const words = {sides: false, top: false, bottom: false};
            const shapes = {top: undefined, bottom: undefined};
            let backdrop = [255, 255, 255], remaining = \(PageEdges.mostElements);
            // An element’s opacity fades everything in it, so `fade` turns a color in there into the one on screen.
            const visit = (element, backing, area, fadeParent) => {
              const box = element.getBoundingClientRect();
              if (!crowds.top(box) && !crowds.bottom(box) && (words.sides || !crowds.sides(box))) return;
              if (remaining-- <= 0) return;
              const style = getComputedStyle(element);
              if (style.display === 'none' || style.opacity === '0') return;
              const opacity = parseFloat(style.opacity);
              const fade = opacity < 1 ? color => fadeParent(mix(color, backing, opacity)) : fadeParent;
              const isVisible = style.visibility === 'visible';
              const fill = !isVisible ? backing :
                style.backgroundImage === 'none' ? blend(style.backgroundColor, backing) : undefined;
              const coversPage = contains(intersection(box, area),
                {left: page.left + 1, top: page.top + 1, right: page.right - 1, bottom: page.bottom - 1});
              if (coversPage) backdrop = fade(fill);
              if (isVisible && (crowds.top(box) || crowds.bottom(box))) {
                const {border, hasBorder} = paintOf(element);
                const isShape = (!coversPage && String(fill) !== String(backing)) || element.localName === 'img' ||
                  hasBorder('Left') || hasBorder('Right');
                const {left, top, right, bottom} = box;
                const painted = isShape ? [box] : [
                  ...(hasBorder('Top') ? [{left, top, right, bottom: top + border('Top')}] : []),
                  ...(hasBorder('Bottom') ? [{left, top: bottom - border('Bottom'), right, bottom}] : [])
                ];
                for (const part of painted.map(part => intersection(part, area)).filter(hasArea)) {
                  for (const edge of ['top', 'bottom']) {
                    if (crowds[edge](part)) shapes[edge] = shapes[edge] ? union(shapes[edge], part) : part;
                  }
                }
              }
              const clip = crop(element);
              const shown = clip ? intersection(area, clip) : area;
              if (!hasArea(shown)) return;
              // Words on a dark band or a picture stand apart from the window already.
              const paper = fade(fill);
              const showsWords = isVisible && paper && isLight(paper) &&
                String(blend(style.color, fill)) !== String(fill);
              for (const child of element.childNodes) {
                if (child.nodeType === Node.ELEMENT_NODE) visit(child, fill, shown, fade);
                if (child.nodeType !== Node.TEXT_NODE || !showsWords) continue;
                for (const line of boxesOfText(child)) {
                  const visible = intersection(line, shown);
                  if (!hasArea(visible)) continue;
                  // A line that goes on past the side belongs to a table that scrolls there.
                  words.sides ||= Math.abs(line.left - page.left) < near || Math.abs(line.right - page.right) < near;
                  words.top ||= crowds.top(visible);
                  words.bottom ||= crowds.bottom(visible);
                }
              }
            };
            visit(content, backdrop, page, color => color);
            if (!backdrop || !isLight(backdrop)) return;
            const needsRoom = edge => words[edge] || (shapes[edge] && (words.sides || !crowds.sides(shapes[edge])));
            const edges = {sides: words.sides, top: !!needsRoom('top'), bottom: !!needsRoom('bottom')};
            return edges.sides || edges.top || edges.bottom ? {color: backdrop, ...edges} : undefined;
          };
          // Links that the sender left uncolored take an ink that suits the background behind them. Record it beside
          // each background, so it inherits and follows the sender’s cascade and media queries. Nothing has to run
          // again when the width or the appearance changes.
          const inkOn = backing => {
            ruler.fillStyle = backing;
            const light = [1, 3, 5].map(i => parseInt(ruler.fillStyle.slice(i, i + 2), 16) / 255)
              .map(level => level <= 0.04045 ? level / 12.92 : ((level + 0.055) / 1.055) ** 2.4)
              .reduce((sum, level, i) => sum + level * [0.2126, 0.7152, 0.0722][i], 0);
            // Start from the system’s link blues, then lighten or darken them for 5.5:1. On colors in between, that
            // ends at white or black, which still get 4.5:1.
            const limit = (least, value, most) => Math.min(most, Math.max(least, value));
            const tint = limit(0.3419, (5.5 * (light + 0.05) - 0.05 - 0.0722) / 0.9278, 1);
            const shade = limit(0, ((light + 0.05) / 5.5 - 0.05) / 0.0722, 0.855);
            return `color(srgb-linear ${light < 0.18 ? [tint, tint, 1].join(' ') : `0 0 ${shade}`})`;
          };
          const inks = new Map();
          const inkFor = ({backgroundColor: color, backgroundImage: image = ''}) => {
            // Match the text on a background that isn’t one color.
            if (image.includes('gradient')) return 'currentcolor';
            if (!color) return '';
            const alpha = Number(/^rgba.*, ([0-9.]+)\\)$/.exec(color)?.[1] ?? 1);
            if (alpha < 0.05 || ['transparent', 'inherit', 'initial', 'unset'].includes(color)) return 'inherit';
            if (alpha < 1 || !CSS.supports('color', color)) return 'currentcolor';
            if (!inks.has(color)) inks.set(color, inkOn(color));
            return inks.get(color);
          };
          const stylesIn = rules => [...rules].flatMap(rule => rule.style ?? stylesIn(rule.cssRules));
          const recordInks = () => {
            const sheets = [...content.querySelectorAll('style')].flatMap(({sheet}) => stylesIn(sheet?.cssRules ?? []));
            const inline = [...content.querySelectorAll('[style*="background"]')].map(({style}) => style);
            for (const style of [...sheets, ...inline]) {
              const [color, image] = ['color', 'image'].map(part => style.getPropertyPriority('background-' + part));
              style.setProperty('--ink', inkFor(style), color || image);
            }
            for (const cell of content.querySelectorAll('[bgcolor]')) {
              const color = cell.getAttribute('bgcolor').toLowerCase();
              cell.style.setProperty('--bgcolor-ink', inkFor({backgroundColor: color}));
            }
          };
          if (document.links.length) recordInks();
          const isLightPage = document.body.dataset.canvas === 'light';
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
            const page = isLightPage ? crowdedEdges(box) : undefined;
            const layout = [box.width, height, ...tops, JSON.stringify(page)].join();
            if (layout !== previous) send({height, tops, page: page ?? null});
            previous = layout;
            updateRing();
          };
          // An image or a width change can push a link past its box, or words to the edge of a light page, without
          // resizing the message.
          let pending = false;
          const recheck = event => {
            if (pending || (event.type === 'resize' && !window.hasOneAxisClip)) return;
            if (!document.links.length && !isLightPage) return;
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
