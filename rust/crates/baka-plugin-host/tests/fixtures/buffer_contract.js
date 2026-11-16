// The same contract runs in desktop Node and in the actual QuickJS host.
globalThis.__bufferContract = function () {
  const error = run => { try { run(); return 'none'; } catch (e) { return e.name; } };
  return {
    copy: (() => {
      const a = Buffer.from([1, 2, 3, 4, 5]);
      const overlap = a.copy(a, 1, 0, 4);
      const target = new Uint8Array(3);
      const truncated = a.copy(target, 1, 1, 5);
      const sameBacking = Buffer.from([0, 1, 2, 3, 4, 5]);
      const from = sameBacking.subarray(0, 4), to = sameBacking.subarray(2);
      const viewCopy = from.copy(to);
      return [overlap, a.toString('hex'), truncated, Array.from(target), viewCopy, sameBacking.toString('hex'), a.copy(Buffer.alloc(0))];
    })(),
    views: (() => {
      const source = Buffer.from([1, 2, 3, 4]);
      const view = Buffer.from(source.buffer, source.byteOffset + 1, 2);
      view[0] = 9;
      source.slice(1, 3)[1] = 7;
      const copied = Buffer.from(new Uint8Array(source.buffer, source.byteOffset, 2));
      copied[0] = 99;
      return [source.toString('hex'), view.toString('hex'), copied.toString('hex'), Buffer.isBuffer(source.subarray(1))];
    })(),
    integerIO: (() => {
      const specs = [
        ['UInt8', 255, 1], ['Int8', -128, 1],
        ['UInt16LE', 65535, 2], ['UInt16BE', 32769, 2], ['Int16LE', -32768, 2], ['Int16BE', -1234, 2],
        ['UInt32LE', 4294967295, 4], ['UInt32BE', 2162219008, 4], ['Int32LE', -2147483648, 4], ['Int32BE', -123456789, 4],
      ];
      return specs.map(([name, value, length]) => {
        const bytes = Buffer.alloc(length + 2, 0xaa);
        return [name, bytes['write' + name](value, 1), bytes.toString('hex'), bytes['read' + name](1)];
      });
    })(),
    variableIntegerIO: (() => {
      const result = [];
      for (let length = 1; length <= 6; length++) {
        for (const endian of ['LE', 'BE']) {
          for (const signed of [false, true]) {
            const kind = signed ? 'Int' : 'UInt';
            const value = signed ? -(2 ** (8 * length - 1)) : 2 ** (8 * length) - 1;
            const bytes = Buffer.alloc(length);
            result.push([kind + endian, length, bytes['write' + kind + endian](value, 0, length), bytes.toString('hex'), bytes['read' + kind + endian](0, length)]);
          }
        }
      }
      return result;
    })(),
    bigintIO: (() => {
      const specs = [['BigUInt64LE', 0xffffffffffffffffn], ['BigUInt64BE', 0x0123456789abcdefn],
        ['BigInt64LE', -0x8000000000000000n], ['BigInt64BE', -1234567890123456789n]];
      return specs.map(([name, value]) => {
        const bytes = Buffer.alloc(10, 0xaa);
        return [name, bytes['write' + name](value, 1), bytes.toString('hex'), bytes['read' + name](1).toString()];
      });
    })(),
    floatIO: (() => {
      const result = [];
      for (const name of ['FloatLE', 'FloatBE', 'DoubleLE', 'DoubleBE']) {
        for (const value of [1.5, -123.25, -0, Infinity]) {
          const bytes = Buffer.alloc(name.startsWith('Float') ? 4 : 8);
          const end = bytes['write' + name](value, 0);
          const read = bytes['read' + name](0);
          result.push([name, end, bytes.toString('hex'), Object.is(read, -0) ? '-0' : String(read)]);
        }
      }
      return result;
    })(),
    encodings: ['utf8', 'utf16le', 'latin1', 'ascii', 'hex', 'base64'].map(encoding => {
      const value = encoding === 'hex' ? '00abff' : encoding === 'base64' ? 'YWJjZA==' : '汽水é';
      const bytes = Buffer.from(value, encoding);
      return [encoding, bytes.toString('hex'), bytes.toString(encoding), Buffer.byteLength(value, encoding)];
    }),
    writesAndFill: (() => {
      const bytes = Buffer.alloc(10, 'ab');
      const written = bytes.write('水', 1, 3, 'utf8');
      bytes.fill('ff', 5, 8, 'hex');
      return [written, bytes.toString('hex'), bytes.toString('hex', 1, 4), bytes.toJSON(), Buffer.allocUnsafe(3).length, Buffer.allocUnsafeSlow(2).length];
    })(),
    searchAndCompare: (() => {
      const bytes = Buffer.from('abcaabc');
      return [bytes.indexOf('abc'), bytes.lastIndexOf('abc'), bytes.indexOf(97, 1), bytes.includes(Buffer.from('aa')),
        bytes.equals(Buffer.from('abcaabc')), Buffer.compare(Buffer.from('a'), Buffer.from('b')),
        bytes.compare(Buffer.from('abc')), Buffer.from('00112233', 'hex').swap16().toString('hex'),
        Buffer.from('00112233', 'hex').swap32().toString('hex'), Buffer.from('0011223344556677', 'hex').swap64().toString('hex')];
    })(),
    errors: [
      () => Buffer.alloc(2).readUInt32BE(0),
      () => Buffer.alloc(4).writeUInt32LE(0xffffffff + 1, 0),
      () => Buffer.alloc(2).writeInt16BE(-32769, 0),
      () => Buffer.alloc(8).writeBigUInt64LE(-1n, 0),
      () => Buffer.alloc(4).readInt16BE(-1),
      () => Buffer.from([1]).copy(null),
      () => Buffer.from([1]).copy(Buffer.alloc(1), -1),
      () => Buffer.alloc(-1),
      () => Buffer.from(new ArrayBuffer(4), 5),
      () => Buffer.from([1, 2, 3]).swap16(),
      () => Buffer.from('value', 'unsupported-encoding'),
    ].map(error),
  };
};
