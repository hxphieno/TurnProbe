// The compiled MoonBit module is prepended by the page. This worker owns the input.
// Never echo source, paths or parser exception messages to the DOM.
let input, codex;
const limit = 2 * 1024 * 1024;
self.onmessage = async ({data}) => {
  const {seq, key, at} = data;
  function reject(problem) { self.postMessage({seq, problem}); }
  try {
    if (data.load) {
      const {file, text} = data;
      if (file) {
        if (file.size > limit) return reject("size");
        const bytes = await file.arrayBuffer();
        if (bytes.byteLength > limit) return reject("size");
        try {
          input = new TextDecoder("utf-8", {fatal:true, ignoreBOM:true}).decode(bytes);
        } catch { return reject("encoding"); }
      } else {
        if (text.length > limit || new TextEncoder().encode(text).length > limit) return reject("size");
        input = text;
      }
      if (!input.trim()) return reject("empty");
      let lines = input.endsWith("\n") ? 0 : 1;
      for (let i=0; i<input.length; ++i) {
        if (input.charCodeAt(i) === 10 && ++lines > 10000) return reject("lines");
      }
      codex = data.codex;
      const desk = JSON.parse(dispatch("workspace", input, "", 0, codex));
      self.postMessage({seq, lines, desk});
    } else {
      const diff = JSON.parse(dispatch("compare", input, key, at, codex));
      self.postMessage({seq, diff});
    }
  } catch { reject("analysis"); }
};
