import 'dart:convert';
import 'dart:typed_data';

import 'strict_json.dart';

/// Amendment-3 capability canonicalization, independent of schema validation.
///
/// This policy is deliberately not request syntax validation: escaped NUL and
/// fractional/exponent tokens can be syntactically valid requests, but cannot
/// occur in a canonical capability document.
String canonicalCapabilityJson(StrictJsonValue value) {
  final result = StringBuffer();
  _writeValue(result, value);
  return result.toString();
}

Uint8List canonicalCapabilityJsonUtf8(StrictJsonValue value) =>
    Uint8List.fromList(utf8.encode(canonicalCapabilityJson(value)));

/// Compare valid decoded strings by Unicode scalar value, not UTF-16 units.
int compareUnicodeScalars(String left, String right) {
  final leftRunes = left.runes.iterator;
  final rightRunes = right.runes.iterator;
  while (true) {
    final hasLeft = leftRunes.moveNext();
    final hasRight = rightRunes.moveNext();
    if (!hasLeft || !hasRight) {
      if (hasLeft) return 1;
      if (hasRight) return -1;
      return 0;
    }
    final order = leftRunes.current.compareTo(rightRunes.current);
    if (order != 0) return order;
  }
}

void _writeValue(StringBuffer result, StrictJsonValue value) {
  switch (value) {
    case StrictJsonObject():
      final members = value.members.toList()
        ..sort((left, right) => compareUnicodeScalars(left.key, right.key));
      final keys = <String>{};
      result.write('{');
      for (var index = 0; index < members.length; index++) {
        final member = members[index];
        if (!keys.add(member.key)) {
          throw const FormatException('Duplicate capability object key');
        }
        if (index != 0) result.write(',');
        _writeString(result, member.key);
        result.write(':');
        _writeValue(result, member.value);
      }
      result.write('}');
    case StrictJsonArray():
      result.write('[');
      for (var index = 0; index < value.items.length; index++) {
        if (index != 0) result.write(',');
        _writeValue(result, value.items[index]);
      }
      result.write(']');
    case StrictJsonString():
      _writeString(result, value.value);
    case StrictJsonNumber():
      if (!value.isIntegerToken || value.integerValue == null) {
        throw const FormatException(
          'Capability numbers must be integer tokens',
        );
      }
      result.write(value.lexeme);
    case StrictJsonBoolean():
      result.write(value.value ? 'true' : 'false');
    case StrictJsonNull():
      result.write('null');
  }
}

void _writeString(StringBuffer result, String value) {
  result.write('"');
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    switch (unit) {
      case 0:
        throw const FormatException('NUL is forbidden in capability strings');
      case 0x22:
        result.write(r'\"');
      case 0x5C:
        result.write(r'\\');
      case 0x08:
        result.write(r'\b');
      case 0x09:
        result.write(r'\t');
      case 0x0A:
        result.write(r'\n');
      case 0x0C:
        result.write(r'\f');
      case 0x0D:
        result.write(r'\r');
      default:
        if (unit < 0x20) {
          result.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else if (unit >= 0xD800 && unit <= 0xDBFF) {
          if (index + 1 >= value.length) {
            throw const FormatException('Unpaired capability surrogate');
          }
          final low = value.codeUnitAt(++index);
          if (low < 0xDC00 || low > 0xDFFF) {
            throw const FormatException('Unpaired capability surrogate');
          }
          result.writeCharCode(unit);
          result.writeCharCode(low);
        } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
          throw const FormatException('Unpaired capability surrogate');
        } else {
          result.writeCharCode(unit);
        }
    }
  }
  result.write('"');
}
