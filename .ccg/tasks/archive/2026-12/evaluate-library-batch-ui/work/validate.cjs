const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const markup = fs.readFileSync(path.join(__dirname, 'library-management.html'), 'utf8');
const script = markup.match(/<script>([\s\S]*?)<\/script>/)[1];
new Function(script);
function element(value) { return {value, handlers:{}, addEventListener(type,fn){this.handlers[type]=fn;}}; }
const mode = element('local'), page = element('library');
const phones = [...markup.matchAll(/class="lb-phone" data-layout="([^"]+)"/g)].map(match => ({...element(),dataset:{layout:match[1]},innerHTML:'',querySelector(){return {focus(){}};}}));
const root = {querySelector(id){return id === '#lb-mode' ? mode : page;},querySelectorAll(){return phones;}};
vm.runInNewContext(script, {document:{getElementById(){return root;}},setTimeout,clearTimeout});
function click(phone,dataset){phone.handlers.click({target:{closest(){return {dataset};}}});}
for(const phone of phones){
  assert.match(phone.innerHTML,/已选 2 项/);
  click(phone,{action:'delete'});
  assert.match(phone.innerHTML,/role="dialog"/);
  click(phone,{action:'dismiss'});
  assert.doesNotMatch(phone.innerHTML,/role="dialog"/);
  click(phone,{action:'all'});
  assert.match(phone.innerHTML,/已选 4 项/);
  click(phone,{action:'cancel'});
  click(phone,{action:'select'});
  click(phone,{item:'a'});
  click(phone,{action:'delete'});
  click(phone,{action:'confirm'});
  assert.match(phone.innerHTML,/已删除 1 项/);
  assert.doesNotMatch(phone.innerHTML,/data-id="a"/);
  click(phone,{action:'menu'});
  click(phone,{action:'sort'});
  click(phone,{top:'d'});
  assert.ok(phone.innerHTML.indexOf('data-id="d"') < phone.innerHTML.indexOf('data-id="b"'));
  click(phone,{action:'cancel'});
  assert.ok(phone.innerHTML.indexOf('data-id="b"') < phone.innerHTML.indexOf('data-id="d"'));
}
mode.value='online';mode.handlers.change();
page.value='playlist';page.handlers.change();
assert.match(phones[0].innerHTML,/在线音乐/);
assert.match(phones[0].innerHTML,/从歌单移除/);
assert.doesNotMatch(phones[0].innerHTML,/删除歌单/);
assert.ok(Buffer.byteLength(markup)<1024*1024);
console.log('Prototype syntax and local selection, confirmation, removal, reorder cancellation and mode/page interactions passed. Browser rendering not inspected.');
