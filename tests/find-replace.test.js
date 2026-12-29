import test from 'node:test';
import assert from 'node:assert/strict';
import { countOccurrences, findOccurrences, replacePlainText } from '../src/features/notes/find-replace.js';

test('查找工具支持中文、大小写忽略与非重叠匹配', () => {
  assert.equal(countOccurrences('Hello hello HELLO', 'hello'), 3);
  assert.equal(countOccurrences('aaaa', 'aa'), 2);
  assert.deepEqual(findOccurrences('方案复盘，方案落地', '方案'), [
    { start: 0, end: 2 },
    { start: 5, end: 7 },
  ]);
});

test('替换纯文本不会把查找内容当成正则表达式', () => {
  assert.deepEqual(replacePlainText('a+b A+B', 'a+b', 'x'), { text: 'x x', count: 2 });
  assert.deepEqual(replacePlainText('hello hello', 'hello', '你好'), { text: '你好 你好', count: 2 });
});
