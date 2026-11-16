//! Pinned Node Buffer compatibility for existing third-party plugins.
//! The upstream implementations and MIT licenses are kept in `buffer/`.

pub const SHIM_JS: &str = concat!(
    "(function () {\n'use strict';\n// [plugin-buffer:node-6.0.3]\nconst factories = {\n'base64-js': function (module, exports, require) {\n",
    include_str!("buffer/base64-js.js"),
    "\n},\n'ieee754': function (module, exports, require) {\n",
    include_str!("buffer/ieee754.js"),
    "\n},\n'buffer': function (module, exports, require) {\n",
    include_str!("buffer/buffer.js"),
    "\n}\n};\nconst cache = Object.create(null);\nfunction load(name) {\n",
    "if (!Object.prototype.hasOwnProperty.call(factories, name)) throw new Error('Unknown Buffer dependency');\n",
    "if (cache[name]) return cache[name].exports;\n",
    "const module = {exports: {}};\ncache[name] = module;\nfactories[name](module, module.exports, load);\nreturn module.exports;\n}\n",
    "const bufferModule = load('buffer');\n",
    include_str!("buffer/compat.js"),
    "\nglobalThis.__baka_buffer_module = bufferModule;\n})();"
);
