const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const directory = path.resolve(__dirname, '../rust/crates/baka-plugin-host/tests');
const source = fs.readFileSync(path.join(directory, 'fixtures/buffer_contract.js'), 'utf8');
const result = vm.runInNewContext(source + '\n__bufferContract();', {Buffer, Uint8Array, ArrayBuffer});
fs.writeFileSync(path.join(directory, 'buffer_node_vectors.json'), JSON.stringify(result, null, 2) + '\n');
console.log(`Generated Node Buffer vectors (${Object.keys(result).length} groups).`);
