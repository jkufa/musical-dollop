nonisolated enum PageColors {
    static let script = """
        (() => {
          const content = document.body.firstElementChild;
          const pen = document.createElement('canvas').getContext('2d', {willReadFrequently: true});
          const solidColor = value => {
            if (!value || value.toLowerCase() === 'currentcolor') return;
            const [color, other] = ['#000', '#fff'].map(start => {
              pen.fillStyle = start;
              pen.fillStyle = value;
              return pen.fillStyle;
            });
            return color === other && color.startsWith('#') ? color : undefined;
          };
          // The reader’s stand-in for the body doesn’t take the colors in its bgcolor and text attributes.
          const pages = [...content.querySelectorAll('delight-message')].map(element => ({
            element, fill: solidColor(element.getAttribute('bgcolor')), ink: solidColor(element.getAttribute('text'))
          })).filter(({fill, ink}) => fill || ink);
          if (!pages.length) return;

          // Any color in the sender’s CSS wins over these. Fills sit beside the sender’s own, where links find them.
          const addStyle = (parent, rules) => {
            const style = document.createElement('style');
            style.textContent = rules.join('\\n');
            parent.prepend(style);
          };
          pages.forEach(({element}, i) => element.dataset.page = i);
          addStyle(content, pages.map(({fill}, i) =>
            fill ? `:where([data-page='${i}'][data-filled]) { background-color: ${fill}; }` : ''));
          const pageProbe = 'rgb(1, 2, 3)', linkProbe = 'rgb(3, 2, 1)';
          addStyle(document.head, [
            ...pages.map(({ink}, i) => `:where([data-page='${i}']) { color: ${ink ?? 'inherit'}; }`),
            `:where([data-probing]) { color: ${pageProbe}; }`,
            `[data-probing], [data-probing] * { --ink: ${linkProbe} !important; }`,
            '[data-words] { color: var(--words) !important; }'
          ]);

          const painted = new Map();
          const paint = (under, over) => {
            const key = under + over;
            if (!painted.has(key)) {
              for (const color of [under, over]) {
                pen.fillStyle = color;
                pen.fillRect(0, 0, 1, 1);
              }
              painted.set(key, `rgb(${[...pen.getImageData(0, 0, 1, 1).data].slice(0, 3).join(', ')})`);
            }
            return painted.get(key);
          };
          const luminance = color => color.match(/[0-9]+/g).map(level => level / 255)
            .map(level => level <= 0.04045 ? level / 12.92 : ((level + 0.055) / 1.055) ** 2.4)
            .reduce((sum, level, i) => sum + level * [0.2126, 0.7152, 0.0722][i], 0);
          const contrast = (color, backings) => Math.min(...backings.map(backing => {
            const [light, dark] = [paint(backing, color), backing].map(luminance).sort((a, b) => b - a);
            return (light + 0.05) / (dark + 0.05);
          }));
          const colorOf = element => getComputedStyle(element).color;

          const remember = find => {
            const known = new Map();
            return element => {
              if (!known.has(element)) known.set(element, find(element));
              return known.get(element);
            };
          };
          // List each element with words of its own that can be seen, and the height of the first line.
          const wordsIn = page => {
            const isCollapsed = remember(element => element !== content && (isCollapsed(element.parentElement) ||
              (getComputedStyle(element).overflowY !== 'visible' && !element.clientHeight)));
            const isShown = remember(element => element.localName !== 'style' && !isCollapsed(element) &&
              element.checkVisibility({visibilityProperty: true, opacityProperty: true}));
            const nodes = document.createTreeWalker(page, NodeFilter.SHOW_TEXT);
            const words = new Map(), range = new Range();
            while (nodes.nextNode()) {
              const text = nodes.currentNode, element = text.parentElement;
              if (!text.data.trim() || !isShown(element)) continue;
              range.selectNodeContents(text);
              const line = [...range.getClientRects()].find(({width, height}) => width > 0 && height > 4);
              if (!line) continue;
              const {y = (line.top + line.bottom) / 2, length = 0} = words.get(element) ?? {};
              words.set(element, {element, y, length: length + text.data.trim().length});
            }
            return [...words.values()];
          };
          // Ask WebKit what each box paints, then stack the ones behind the words. A gradient can show any stop.
          const readBackings = () => {
            const layersOf = remember(element => {
              const below = element.parentElement ? layersOf(element.parentElement) : [];
              const {backgroundColor: color, backgroundImage, visibility} = getComputedStyle(element);
              const stops = backgroundImage.match(/rgba?\\([^)]*\\)/g) ?? [];
              const isClear = visibility !== 'visible' || (!stops.length && /^rgba.*, 0\\)$/.test(color));
              return isClear ? below : [...below, {color, stops, boxes: [...element.getClientRects()]}];
            });
            return ({element, y}) => layersOf(element)
              .filter(({boxes}) => boxes.some(({top, bottom}) => top <= y && bottom >= y))
              .reduce((backings, {color, stops}) => {
                const under = backings.map(backing => paint(backing, color));
                if (!stops.length) return under;
                return [...new Set(under.flatMap(base => stops.map(stop => paint(base, stop))))];
              }, ['rgb(255, 255, 255)']);
          };

          const isDark = matchMedia('(prefers-color-scheme: dark)');
          const adapt = ({element: page, fill, ink}) => {
            const words = wordsIn(page);
            page.toggleAttribute('data-probing', true);
            const sources = words.map(({element}) => colorOf(element));
            page.removeAttribute('data-probing');
            const inherited = words.filter((_, i) => sources[i] === pageProbe);
            const chosen = words.filter((_, i) => ![pageProbe, linkProbe].includes(sources[i]));
            // Leave the page unpainted if that keeps more of the sender’s colored words visible. A dark design can
            // color words for a dark page, and mail cached by older versions has lost its text color.
            const lostWith = isFilled => {
              page.toggleAttribute('data-filled', isFilled);
              const backingsOf = readBackings();
              return chosen.filter(word => contrast(colorOf(word.element), backingsOf(word)) < 3)
                .reduce((sum, {length}) => sum + length, 0);
            };
            const isMadeForPage = ink && !isDark.matches;
            page.toggleAttribute('data-filled', Boolean(fill) && (isMadeForPage || lostWith(true) <= lostWith(false)));
            // Words that only inherit the page’s color get white or black where it would be hard to read.
            const least = fill && ink ? 3 : 4.5, backings = inherited.map(readBackings());
            const pageInk = inherited.length ? colorOf(inherited[0].element) : '';
            inherited.forEach(({element}, i) => {
              const color = element.closest('[data-words]')?.dataset.words ?? pageInk;
              const isLegible = color => contrast(color, backings[i]) >= least;
              if (isLegible(color)) return;
              const choices = [pageInk, 'white', 'black'];
              const readable = choices.find(isLegible) ??
                choices.reduce((a, b) => contrast(b, backings[i]) > contrast(a, backings[i]) ? b : a);
              element.dataset.words = readable;
              element.style.setProperty('--words', readable);
            });
          };
          const update = () => {
            for (const element of content.querySelectorAll('[data-words]')) delete element.dataset.words;
            pages.forEach(adapt);
          };
          const queries = [...content.querySelectorAll('style')].flatMap(({sheet}) => [...(sheet?.cssRules ?? [])])
            .flatMap(({media}) => media?.mediaText ?? []);
          for (const query of new Set([isDark.media, ...queries])) matchMedia(query).addEventListener('change', update);
          update();
        })();
        """
}
