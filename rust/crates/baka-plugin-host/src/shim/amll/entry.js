import { DOMParser } from '@xmldom/xmldom';
import LyricParser from './lyric-parser.compiled.js';
// AMLL requires iTunes line keys; generic TTML often omits them.
class LyricDOMParser extends DOMParser {
  parseFromString(source, type) {
    const doc = super.parseFromString(source, type);
    const ns = 'http://music.apple.com/lyric-ttml-internal';
    const lines = Array.from(doc.getElementsByTagName('p'));
    lines.forEach((line, index) => {
      if (!line.getAttributeNS(ns, 'key')) line.setAttributeNS(ns, 'itunes:key', `baka-${index}`);
    });
    return doc;
  }
}
globalThis.DOMParser = LyricDOMParser;
globalThis.__bakaParseLyric = (lyric, musicItem) => new LyricParser(lyric.rawLrc || '', {
  translation: lyric.translation, romanization: lyric.romanization,
  format: lyric.format, musicItem,
}).getLyricItems();
