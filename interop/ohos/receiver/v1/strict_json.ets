// Strict JSON syntax and deterministic scalar-value canonicalization shared by
// portable receiver modules. Genuine ArkTS compilation is a separate hosted gate.

export class StrictJsonError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(code);
    this.code = code;
    this.name = 'StrictJsonError';
  }
}

export class StrictJsonNumber {
  readonly raw: string;
  constructor(raw: string) { this.raw = raw; }
}

export class StrictJsonMember {
  readonly key: string;
  readonly value: StrictJsonValue;
  constructor(key: string, value: StrictJsonValue) { this.key = key; this.value = value; }
}

export class StrictJsonArray {
  readonly items: readonly StrictJsonValue[];
  constructor(items: readonly StrictJsonValue[]) { this.items = items; }
}

interface UnicodeScalar {
  readonly point: number;
  readonly width: number;
}

export class StrictJsonObject {
  private readonly values: Map<string, StrictJsonValue>;

  constructor(values: Map<string, StrictJsonValue>) {
    this.values = new Map(values);
  }

  get size(): number { return this.values.size; }
  get(key: string): StrictJsonValue | undefined { return this.values.get(key); }
  has(key: string): boolean { return this.values.has(key); }
  keys(): string[] { return Array.from(this.values.keys()); }
  entries(): StrictJsonMember[] {
    const result: StrictJsonMember[] = [];
    this.values.forEach((value: StrictJsonValue, key: string) => {
      result.push(new StrictJsonMember(key, value));
    });
    return result;
  }
}

export type StrictJsonValue = null | boolean | string | StrictJsonNumber | StrictJsonArray | StrictJsonObject;

export interface StrictJsonOptions {
  readonly rejectNul?: boolean;
  readonly rejectNonInteger?: boolean;
  readonly maxBytes?: number | null;
}

export function isStrictJsonObject(value: StrictJsonValue): boolean {
  return value instanceof StrictJsonObject;
}

export function jsonInteger(value: StrictJsonValue | undefined): number | null {
  if (!(value instanceof StrictJsonNumber) || !/^-?(0|[1-9][0-9]*)$/.test(value.raw)) return null;
  const parsed = Number(value.raw);
  return Number.isSafeInteger(parsed) ? parsed : null;
}

function scalarAt(value: string, index: number): UnicodeScalar {
  const first = value.charCodeAt(index);
  if (first >= 0xd800 && first <= 0xdbff) {
    if (index + 1 >= value.length) throw new StrictJsonError('unicode');
    const second = value.charCodeAt(index + 1);
    if (second < 0xdc00 || second > 0xdfff) throw new StrictJsonError('unicode');
    return { point: 0x10000 + ((first - 0xd800) << 10) + second - 0xdc00, width: 2 };
  }
  if (first >= 0xdc00 && first <= 0xdfff) throw new StrictJsonError('unicode');
  return { point: first, width: 1 };
}

export function strictUtf8(value: string, rejectNul = false): Uint8Array {
  const output: number[] = [];
  for (let index = 0; index < value.length;) {
    const scalar = scalarAt(value, index);
    const point = scalar.point;
    if (rejectNul && point === 0) throw new StrictJsonError('nul');
    if (point <= 0x7f) output.push(point);
    else if (point <= 0x7ff) {
      output.push(0xc0 | (point >> 6), 0x80 | (point & 0x3f));
    } else if (point <= 0xffff) {
      output.push(0xe0 | (point >> 12), 0x80 | ((point >> 6) & 0x3f), 0x80 | (point & 0x3f));
    } else {
      output.push(0xf0 | (point >> 18), 0x80 | ((point >> 12) & 0x3f),
        0x80 | ((point >> 6) & 0x3f), 0x80 | (point & 0x3f));
    }
    index += scalar.width;
  }
  return new Uint8Array(output);
}

class Parser {
  private offset = 0;
  private depth = 0;
  private readonly source: string;
  private readonly options: StrictJsonOptions;

  constructor(source: string, options: StrictJsonOptions) { this.source = source; this.options = options; }

  parse(): StrictJsonValue {
    this.space();
    const value = this.value();
    this.space();
    if (this.offset !== this.source.length) throw new StrictJsonError('syntax');
    return value;
  }

  private value(): StrictJsonValue {
    const character = this.source[this.offset];
    if (character === '"') return this.string();
    if (character === '{' || character === '[') {
      this.depth++;
      if (this.depth > 64) throw new StrictJsonError('depth');
      const result = character === '{' ? this.object() : this.array();
      this.depth--;
      return result;
    }
    if (character === 't' && this.take('true')) return true;
    if (character === 'f' && this.take('false')) return false;
    if (character === 'n' && this.take('null')) return null;
    return this.number();
  }

  private object(): StrictJsonObject {
    this.offset++;
    this.space();
    const result = new Map<string, StrictJsonValue>();
    if (this.source[this.offset] === '}') {
      this.offset++;
      return new StrictJsonObject(result);
    }
    while (true) {
      if (this.source[this.offset] !== '"') throw new StrictJsonError('syntax');
      const key = this.string();
      if (result.has(key)) throw new StrictJsonError('duplicate_key');
      this.space();
      if (this.source[this.offset++] !== ':') throw new StrictJsonError('syntax');
      this.space();
      result.set(key, this.value());
      this.space();
      const separator = this.source[this.offset++];
      if (separator === '}') return new StrictJsonObject(result);
      if (separator !== ',') throw new StrictJsonError('syntax');
      this.space();
    }
  }

  private array(): StrictJsonArray {
    this.offset++;
    this.space();
    const result: StrictJsonValue[] = [];
    if (this.source[this.offset] === ']') {
      this.offset++;
      return new StrictJsonArray(result);
    }
    while (true) {
      result.push(this.value());
      this.space();
      const separator = this.source[this.offset++];
      if (separator === ']') return new StrictJsonArray(result);
      if (separator !== ',') throw new StrictJsonError('syntax');
      this.space();
    }
  }

  private string(): string {
    this.offset++;
    let result = '';
    while (this.offset < this.source.length) {
      const unit = this.source.charCodeAt(this.offset);
      if (unit === 0x22) {
        this.offset++;
        strictUtf8(result, this.options.rejectNul === true);
        return result;
      }
      if (unit < 0x20) throw new StrictJsonError('syntax');
      if (unit === 0x5c) {
        this.offset++;
        if (this.offset >= this.source.length) throw new StrictJsonError('syntax');
        const escaped = this.source[this.offset++];
        if (escaped === '"' || escaped === '\\' || escaped === '/') result += escaped;
        else if (escaped === 'b') result += '\b';
        else if (escaped === 'f') result += '\f';
        else if (escaped === 'n') result += '\n';
        else if (escaped === 'r') result += '\r';
        else if (escaped === 't') result += '\t';
        else if (escaped === 'u') result += this.unicodeEscape();
        else throw new StrictJsonError('syntax');
        continue;
      }
      const scalar = scalarAt(this.source, this.offset);
      result += this.source.slice(this.offset, this.offset + scalar.width);
      this.offset += scalar.width;
    }
    throw new StrictJsonError('syntax');
  }

  private unicodeEscape(): string {
    const first = this.hexCodeUnit();
    if (first >= 0xdc00 && first <= 0xdfff) throw new StrictJsonError('unicode');
    if (first < 0xd800 || first > 0xdbff) return String.fromCharCode(first);
    if (this.source[this.offset] !== '\\' || this.source[this.offset + 1] !== 'u') {
      throw new StrictJsonError('unicode');
    }
    this.offset += 2;
    const second = this.hexCodeUnit();
    if (second < 0xdc00 || second > 0xdfff) throw new StrictJsonError('unicode');
    const point = 0x10000 + ((first - 0xd800) << 10) + second - 0xdc00;
    return String.fromCharCode(0xd800 + ((point - 0x10000) >> 10), 0xdc00 + ((point - 0x10000) & 0x3ff));
  }

  private hexCodeUnit(): number {
    let value = 0;
    for (let count = 0; count < 4; count++) {
      const digit = this.source[this.offset++];
      if (digit === undefined) throw new StrictJsonError('syntax');
      const code = digit.charCodeAt(0);
      let part = -1;
      if (code >= 0x30 && code <= 0x39) part = code - 0x30;
      else if (code >= 0x41 && code <= 0x46) part = code - 0x41 + 10;
      else if (code >= 0x61 && code <= 0x66) part = code - 0x61 + 10;
      if (part < 0) throw new StrictJsonError('syntax');
      value = (value << 4) | part;
    }
    return value;
  }

  private number(): StrictJsonNumber {
    const rest = this.source.slice(this.offset);
    const match = /^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/.exec(rest);
    if (match === null) throw new StrictJsonError('syntax');
    this.offset += match[0].length;
    if (this.options.rejectNonInteger === true && !/^-?(0|[1-9][0-9]*)$/.test(match[0])) {
      throw new StrictJsonError('number');
    }
    return new StrictJsonNumber(match[0]);
  }

  private take(value: string): boolean {
    if (!this.source.startsWith(value, this.offset)) return false;
    this.offset += value.length;
    return true;
  }

  private space(): void {
    while (/^[\u0009\u000a\u000d\u0020]$/.test(this.source[this.offset] ?? '')) this.offset++;
  }
}

export function parseStrictJson(text: string, options: StrictJsonOptions = {}): StrictJsonValue {
  const maxBytes = options.maxBytes;
  if (maxBytes !== undefined && maxBytes !== null) {
    if (!Number.isSafeInteger(maxBytes) || maxBytes < 0 || text.length > maxBytes) throw new StrictJsonError('size');
  }
  const bytes = strictUtf8(text, options.rejectNul === true);
  if (maxBytes !== undefined && maxBytes !== null && bytes.length > maxBytes) throw new StrictJsonError('size');
  return new Parser(text, options).parse();
}

export function compareUnicodeScalars(left: string, right: string): number {
  let leftIndex = 0;
  let rightIndex = 0;
  while (leftIndex < left.length && rightIndex < right.length) {
    const a = scalarAt(left, leftIndex);
    const b = scalarAt(right, rightIndex);
    if (a.point !== b.point) return a.point - b.point;
    leftIndex += a.width;
    rightIndex += b.width;
  }
  return leftIndex === left.length ? (rightIndex === right.length ? 0 : -1) : 1;
}

function quote(value: string): string {
  strictUtf8(value, true);
  let output = '"';
  for (let index = 0; index < value.length;) {
    const scalar = scalarAt(value, index);
    const point = scalar.point;
    if (point === 0x22) output += '\\"';
    else if (point === 0x5c) output += '\\\\';
    else if (point === 0x08) output += '\\b';
    else if (point === 0x09) output += '\\t';
    else if (point === 0x0a) output += '\\n';
    else if (point === 0x0c) output += '\\f';
    else if (point === 0x0d) output += '\\r';
    else if (point < 0x20) output += `\\u00${point.toString(16).padStart(2, '0')}`;
    else output += value.slice(index, index + scalar.width);
    index += scalar.width;
  }
  return `${output}"`;
}

export function canonicalJson(value: StrictJsonValue): string {
  if (value === null) return 'null';
  if (typeof value === 'boolean') return value ? 'true' : 'false';
  if (typeof value === 'string') return quote(value);
  if (value instanceof StrictJsonNumber) {
    if (!/^-?(0|[1-9][0-9]*)$/.test(value.raw)) throw new StrictJsonError('number');
    return value.raw;
  }
  if (value instanceof StrictJsonArray) return `[${value.items.map(canonicalJson).join(',')}]`;
  const object = value as StrictJsonObject;
  const keys = object.keys().sort(compareUnicodeScalars);
  const members = keys.map(key => `${quote(key)}:${canonicalJson(object.get(key) as StrictJsonValue)}`);
  return `{${members.join(',')}}`;
}

export function strictObjectKeys(value: StrictJsonObject, required: readonly string[], optional: readonly string[] = []): boolean {
  const allowed = new Set<string>([...required, ...optional]);
  const keys = value.keys();
  return required.every(key => value.has(key)) && keys.every(key => allowed.has(key));
}
