// Modern Node accepts Uint8Array destinations, while buffer 6 requires Buffer.
// The view preserves offsets and shares the destination's original backing.
const Buffer = bufferModule.Buffer;
const copy = Buffer.prototype.copy;
Buffer.prototype.copy = function (target, targetStart, sourceStart, sourceEnd) {
  if (target instanceof Uint8Array && !Buffer.isBuffer(target)) {
    target = Buffer.from(target.buffer, target.byteOffset, target.byteLength);
  }
  return copy.call(this, target, targetStart, sourceStart, sourceEnd);
};

// Node validates explicit concat lengths even when all source buffers are empty.
// An empty list has its own longstanding early-return behavior.
const concat = Buffer.concat;
Buffer.concat = function (list, totalLength) {
  if (Array.isArray(list) && list.length === 0) return concat(list, totalLength);
  if (totalLength !== undefined) {
    if (typeof totalLength !== 'number') throw new TypeError('Invalid Buffer length');
    if (!Number.isSafeInteger(totalLength) || totalLength < 0 || totalLength > 0xffffffff) {
      throw new RangeError('Invalid Buffer length');
    }
  }
  return concat(list, totalLength);
};
