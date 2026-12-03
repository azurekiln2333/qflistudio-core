import 'dart:convert';

/// A JSON value parsed without losing object-member or number-token details.
sealed class StrictJsonValue {
  const StrictJsonValue();
}

/// A JSON object whose members retain source order and decoded key spellings.
///
/// Duplicate decoded keys are rejected by [parseStrictJson] before an instance
/// is returned.
final class StrictJsonObject extends StrictJsonValue {
  factory StrictJsonObject(Iterable<StrictJsonMember> members) {
    final copiedMembers = List<StrictJsonMember>.of(members);
    final values = <String, StrictJsonValue>{};
    for (final member in copiedMembers) {
      if (values.containsKey(member.key)) {
        throw FormatException('Duplicate decoded object key: ${member.key}');
      }
      values[member.key] = member.value;
    }
    return StrictJsonObject._(
      List<StrictJsonMember>.unmodifiable(copiedMembers),
      Map<String, StrictJsonValue>.unmodifiable(values),
    );
  }

  StrictJsonObject._(this.members, this._byKey);

  final List<StrictJsonMember> members;
  final Map<String, StrictJsonValue> _byKey;

  StrictJsonValue? operator [](String decodedKey) => _byKey[decodedKey];

  bool containsKey(String decodedKey) => _byKey.containsKey(decodedKey);
}

/// One decoded key/value pair in a [StrictJsonObject].
final class StrictJsonMember {
  const StrictJsonMember(this.key, this.value);

  final String key;
  final StrictJsonValue value;
}

/// A JSON array preserving element order.
final class StrictJsonArray extends StrictJsonValue {
  StrictJsonArray(Iterable<StrictJsonValue> items)
      : items = List<StrictJsonValue>.unmodifiable(items);

  final List<StrictJsonValue> items;
}

/// A decoded JSON string.
final class StrictJsonString extends StrictJsonValue {
  const StrictJsonString(this.value);

  final String value;
}

/// A JSON number retaining its exact source spelling.
final class StrictJsonNumber extends StrictJsonValue {
  StrictJsonNumber(this.lexeme)
      : isIntegerToken = !_fractionOrExponent.hasMatch(lexeme),
        integerValue = !_fractionOrExponent.hasMatch(lexeme)
            ? BigInt.tryParse(lexeme)
            : null;

  static final RegExp _fractionOrExponent = RegExp(r'[.eE]');

  final String lexeme;
  final bool isIntegerToken;
  final BigInt? integerValue;
}

/// A JSON boolean.
final class StrictJsonBoolean extends StrictJsonValue {
  const StrictJsonBoolean(this.value);

  final bool value;
}

/// The JSON null literal.
final class StrictJsonNull extends StrictJsonValue {
  const StrictJsonNull();
}

/// Parse JSON text with strict JSON grammar and preserved lexical information.
///
/// Only the four JSON whitespace characters are accepted. Object keys are
/// compared after escape decoding, so duplicate spellings such as `"a"` and
/// `"\\u0061"` are rejected. Valid fractional and exponent number tokens are
/// retained for callers that need to distinguish syntax from semantic policy.
StrictJsonValue parseStrictJson(String source, {int maxDepth = 128}) {
  if (maxDepth < 0) {
    throw ArgumentError.value(maxDepth, 'maxDepth', 'must not be negative');
  }
  return _StrictJsonParser(source, maxDepth).parse();
}

/// Strictly decode UTF-8 bytes and parse the resulting JSON document.
StrictJsonValue parseStrictJsonBytes(List<int> bytes, {int maxDepth = 128}) {
  for (final byte in bytes) {
    if (byte < 0 || byte > 255) {
      throw const FormatException('JSON input contains a non-byte value');
    }
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    throw const FormatException('JSON input must not contain a UTF-8 BOM');
  }
  final source = utf8.decode(bytes, allowMalformed: false);
  return parseStrictJson(source, maxDepth: maxDepth);
}

final class _StrictJsonParser {
  _StrictJsonParser(this.source, this.maxDepth);

  final String source;
  final int maxDepth;
  int _offset = 0;

  StrictJsonValue parse() {
    _skipWhitespace();
    final value = _parseValue(0);
    _skipWhitespace();
    if (!_atEnd) _fail('Unexpected trailing content');
    return value;
  }

  StrictJsonValue _parseValue(int containerDepth) {
    if (_atEnd) _fail('Expected a JSON value');
    final unit = _peek;
    switch (unit) {
      case 0x7B: // {
        return _parseObject(containerDepth + 1);
      case 0x5B: // [
        return _parseArray(containerDepth + 1);
      case 0x22: // "
        return StrictJsonString(_parseString());
      case 0x74: // t
        _expectLiteral('true');
        return const StrictJsonBoolean(true);
      case 0x66: // f
        _expectLiteral('false');
        return const StrictJsonBoolean(false);
      case 0x6E: // n
        _expectLiteral('null');
        return const StrictJsonNull();
      default:
        if (unit == 0x2D || _isDigit(unit)) {
          return StrictJsonNumber(_parseNumber());
        }
        _fail('Expected a JSON value');
    }
  }

  StrictJsonObject _parseObject(int depth) {
    _checkDepth(depth);
    _offset++; // {
    _skipWhitespace();
    final members = <StrictJsonMember>[];
    final keys = <String>{};
    if (_consume(0x7D)) return StrictJsonObject(members);

    while (true) {
      if (_atEnd || _peek != 0x22) _fail('Expected an object key string');
      final key = _parseString();
      if (!keys.add(key)) _fail('Duplicate decoded object key');
      _skipWhitespace();
      _expect(0x3A, 'Expected : after object key');
      _skipWhitespace();
      members.add(StrictJsonMember(key, _parseValue(depth)));
      _skipWhitespace();
      if (_consume(0x7D)) return StrictJsonObject(members);
      _expect(0x2C, 'Expected , or } in object');
      _skipWhitespace();
    }
  }

  StrictJsonArray _parseArray(int depth) {
    _checkDepth(depth);
    _offset++; // [
    _skipWhitespace();
    final items = <StrictJsonValue>[];
    if (_consume(0x5D)) return StrictJsonArray(items);

    while (true) {
      items.add(_parseValue(depth));
      _skipWhitespace();
      if (_consume(0x5D)) return StrictJsonArray(items);
      _expect(0x2C, 'Expected , or ] in array');
      _skipWhitespace();
    }
  }

  String _parseString() {
    _expect(0x22, 'Expected string');
    final result = StringBuffer();
    while (!_atEnd) {
      final unit = source.codeUnitAt(_offset++);
      if (unit == 0x22) return result.toString();
      if (unit < 0x20) _fail('Unescaped control character in string');
      if (unit == 0x5C) {
        _parseEscape(result);
      } else if (_isHighSurrogate(unit)) {
        if (_atEnd || !_isLowSurrogate(source.codeUnitAt(_offset))) {
          _fail('Unpaired high surrogate in string');
        }
        final low = source.codeUnitAt(_offset++);
        result.writeCharCode(unit);
        result.writeCharCode(low);
      } else if (_isLowSurrogate(unit)) {
        _fail('Unpaired low surrogate in string');
      } else {
        result.writeCharCode(unit);
      }
    }
    _fail('Unterminated string');
  }

  void _parseEscape(StringBuffer result) {
    if (_atEnd) _fail('Incomplete string escape');
    final escape = source.codeUnitAt(_offset++);
    switch (escape) {
      case 0x22:
        result.write('"');
        break;
      case 0x5C:
        result.writeCharCode(0x5C);
        break;
      case 0x2F:
        result.write('/');
        break;
      case 0x62:
        result.writeCharCode(0x08);
        break;
      case 0x66:
        result.writeCharCode(0x0C);
        break;
      case 0x6E:
        result.writeCharCode(0x0A);
        break;
      case 0x72:
        result.writeCharCode(0x0D);
        break;
      case 0x74:
        result.writeCharCode(0x09);
        break;
      case 0x75:
        _parseUnicodeEscape(result);
        break;
      default:
        _fail('Invalid string escape');
    }
  }

  void _parseUnicodeEscape(StringBuffer result) {
    final first = _parseHexCodeUnit();
    if (_isHighSurrogate(first)) {
      if (_offset + 2 > source.length ||
          source.codeUnitAt(_offset) != 0x5C ||
          source.codeUnitAt(_offset + 1) != 0x75) {
        _fail('Unpaired high surrogate escape');
      }
      _offset += 2;
      final second = _parseHexCodeUnit();
      if (!_isLowSurrogate(second)) _fail('Invalid surrogate pair');
      result.writeCharCode(first);
      result.writeCharCode(second);
      return;
    }
    if (_isLowSurrogate(first)) _fail('Unpaired low surrogate escape');
    result.writeCharCode(first);
  }

  int _parseHexCodeUnit() {
    if (_offset + 4 > source.length) _fail('Incomplete Unicode escape');
    var value = 0;
    for (var index = 0; index < 4; index++) {
      final digit = _hexValue(source.codeUnitAt(_offset++));
      if (digit < 0) _fail('Invalid Unicode escape');
      value = (value << 4) | digit;
    }
    return value;
  }

  String _parseNumber() {
    final start = _offset;
    _consume(0x2D); // -
    if (_atEnd) _fail('Incomplete number');

    if (_consume(0x30)) {
      if (!_atEnd && _isDigit(_peek)) _fail('Leading zero in number');
    } else {
      if (_atEnd || !_isNonZeroDigit(_peek)) _fail('Invalid integer part');
      _offset++;
      while (!_atEnd && _isDigit(_peek)) {
        _offset++;
      }
    }

    if (_consume(0x2E)) {
      if (_atEnd || !_isDigit(_peek)) _fail('Invalid fraction');
      while (!_atEnd && _isDigit(_peek)) {
        _offset++;
      }
    }

    if (!_atEnd && (_peek == 0x65 || _peek == 0x45)) {
      _offset++;
      if (!_atEnd && (_peek == 0x2B || _peek == 0x2D)) _offset++;
      if (_atEnd || !_isDigit(_peek)) _fail('Invalid exponent');
      while (!_atEnd && _isDigit(_peek)) {
        _offset++;
      }
    }
    return source.substring(start, _offset);
  }

  void _expectLiteral(String literal) {
    if (!source.startsWith(literal, _offset)) _fail('Invalid literal');
    _offset += literal.length;
  }

  void _skipWhitespace() {
    while (!_atEnd) {
      switch (_peek) {
        case 0x20: // space
        case 0x09: // tab
        case 0x0A: // LF
        case 0x0D: // CR
          _offset++;
          break;
        default:
          return;
      }
    }
  }

  void _checkDepth(int depth) {
    if (depth > maxDepth) _fail('Maximum JSON nesting depth exceeded');
  }

  void _expect(int unit, String message) {
    if (!_consume(unit)) _fail(message);
  }

  bool _consume(int unit) {
    if (!_atEnd && _peek == unit) {
      _offset++;
      return true;
    }
    return false;
  }

  Never _fail(String message) =>
      throw FormatException('$message at offset $_offset', source, _offset);

  bool get _atEnd => _offset >= source.length;
  int get _peek => source.codeUnitAt(_offset);

  static bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;
  static bool _isNonZeroDigit(int unit) => unit >= 0x31 && unit <= 0x39;
  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
  static bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

  static int _hexValue(int unit) {
    if (unit >= 0x30 && unit <= 0x39) return unit - 0x30;
    if (unit >= 0x41 && unit <= 0x46) return unit - 0x41 + 10;
    if (unit >= 0x61 && unit <= 0x66) return unit - 0x61 + 10;
    return -1;
  }
}
