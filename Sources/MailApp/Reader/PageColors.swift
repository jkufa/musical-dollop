nonisolated enum PageColors {
    static let script = """
        (() => {
          const content = document.body.firstElementChild;
          const colored = [...content.querySelectorAll('delight-message:is([bgcolor], [text])')];
          if (!colored.length) return;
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
          const pages = colored.map(element => ({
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

          const remember = find => {
            const known = new Map();
            return key => {
              if (!known.has(key)) known.set(key, find(key));
              return known.get(key);
            };
          };
          const levelsOf = color => color.match(/[0-9]+/g).map(Number);
          const luminance = remember(color => levelsOf(color).map(level => level / 255)
            .map(level => level <= 0.04045 ? level / 12.92 : ((level + 0.055) / 1.055) ** 2.4)
            .reduce((sum, level, i) => sum + level * [0.2126, 0.7152, 0.0722][i], 0));
          const painted = remember(layers => {
            for (const color of layers.split('|')) {
              pen.fillStyle = color;
              pen.fillRect(0, 0, 1, 1);
            }
            return `rgb(${[...pen.getImageData(0, 0, 1, 1).data].slice(0, 3).join(', ')})`;
          });
          const paint = (under, over) => painted(`${under}|${over}`);
          // Two colors bound everything that a background can show, however many gradients it stacks.
          const boundsOf = colors => {
            const levels = colors.map(levelsOf);
            return [Math.min, Math.max].map(limit =>
              `rgb(${[0, 1, 2].map(i => limit(...levels.map(level => level[i]))).join(', ')})`).join('|');
          };
          const contrast = (color, bounds) => {
            const pairs = bounds.split('|').map(under => [luminance(paint(under, color)), luminance(under)]);
            // Words lighter than one bound and darker than the other can vanish in between.
            const isBetween = pairs.some(([words, under]) => words > under) &&
              pairs.some(([words, under]) => words < under);
            return isBetween ? 1 : Math.min(...pairs.map(([words, under]) =>
              (Math.max(words, under) + 0.05) / (Math.min(words, under) + 0.05)));
          };
          const colorOf = element => getComputedStyle(element).color;

          const wordsIn = page => {
            const nodes = document.createTreeWalker(page, NodeFilter.SHOW_TEXT), words = new Map();
            while (nodes.nextNode()) {
              const text = nodes.currentNode, element = text.parentElement, {length} = text.data.trim();
              if (!length || element.localName === 'style') continue;
              const word = words.get(element) ?? {element, texts: [], length: 0};
              word.texts.push(text);
              word.length += length;
              words.set(element, word);
            }
            return [...words.values()];
          };
          // Keep the words that can be seen, with the height of their first line.
          const readLines = () => {
            const isCollapsed = remember(element => element !== content && (isCollapsed(element.parentElement) ||
              (getComputedStyle(element).overflowY !== 'visible' && !element.clientHeight)));
            const range = new Range();
            return words => words.flatMap(word => {
              const isShown = word.element.checkVisibility({visibilityProperty: true, opacityProperty: true});
              if (!isShown || isCollapsed(word.element)) return [];
              for (const text of word.texts) {
                range.selectNodeContents(text);
                const line = [...range.getClientRects()].find(({width, height}) => width > 0 && height > 4);
                if (line) return [{...word, y: (line.top + line.bottom) / 2}];
              }
              return [];
            });
          };
          // Ask WebKit what each box paints, then stack the boxes behind the words.
          const readBackings = () => {
            const boxesOf = remember(element => {
              const below = element.parentElement ? boxesOf(element.parentElement) : [];
              const {backgroundColor, backgroundImage, visibility} = getComputedStyle(element);
              const gradients = backgroundImage.split(/, (?=none|[a-z-]+-gradient)/).reverse()
                .map(image => image.match(/rgba?\\([^)]*\\)/g) ?? []);
              const isClear = /^rgba.*, 0\\)$/.test(backgroundColor);
              const layers = [isClear ? [] : [backgroundColor], ...gradients].filter(colors => colors.length);
              if (visibility !== 'visible' || !layers.length) return below;
              const {top, bottom} = element.getBoundingClientRect();
              const over = remember(bounds => layers.reduce((under, colors) => boundsOf(
                under.split('|').flatMap(color => colors.map(stop => paint(color, stop)))), bounds));
              return [...below, {top, bottom, over}];
            });
            return ({element, y}) => boxesOf(element).filter(({top, bottom}) => top <= y && bottom >= y)
              .reduce((under, {over}) => over(under), 'rgb(255, 255, 255)');
          };

          const isDark = matchMedia('(prefers-color-scheme: dark)');
          const adapt = ({element: page, fill, ink}) => {
            const words = wordsIn(page);
            page.toggleAttribute('data-probing', true);
            for (const word of words) word.color = colorOf(word.element);
            page.removeAttribute('data-probing');
            page.toggleAttribute('data-filled', Boolean(fill));
            // Measuring lines is slow, so do it only for words that need a decision.
            const measure = readLines();
            const isMadeForPage = ink && !isDark.matches;
            if (fill && !isMadeForPage) {
              const chosen = measure(words.filter(({color}) => ![pageProbe, linkProbe].includes(color)));
              const lost = () => {
                const backingsOf = readBackings();
                return chosen.filter(word => contrast(word.color, backingsOf(word)) < 3)
                  .reduce((sum, {length}) => sum + length, 0);
              };
              // Leave the page unpainted if that keeps more of the sender’s colored words visible. A dark design can
              // color words for a dark page, and mail cached by older versions has lost its text color.
              const lostOnPage = lost();
              if (lostOnPage) {
                page.removeAttribute('data-filled');
                page.toggleAttribute('data-filled', lostOnPage <= lost());
              }
            }
            // Words that only inherit the page’s color get white or black where it would be hard to read.
            const inherited = measure(words.filter(({color}) => color === pageProbe));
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
