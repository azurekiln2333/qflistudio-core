// Material Symbols SVG `d` 串的轻量解析器。
//
// 预览原型 `preview/icons.js` 用 Material Symbols Rounded 的 `d` 字符串
// （viewBox `0 -960 960 960`）。为了在客户端内嵌同一套字形、不引入联网
// 字体，这里把 `d` 解析成 Flutter `Path`，由 `SymbolIcon` 绘制。
//
// 支持 Material Symbols 实际用到的命令（绝对大写与相对小写）：M L H V C
// S Q T Z。三次贝塞尔 C/S 原样保留，二次 Q/T 按标准公式升阶成三次贝塞尔。
// 解析失败抛 [FormatException]，调用方应在资源定义期就保证串合法。
//
// 只读、不联网、不依赖第三方包：仅 dart:ui。

import 'dart:ui';

/// 解析 SVG path `d` 字符串为 Flutter [Path]。
///
/// [fillType] 默认 [PathFillType.nonZero]，与 Material Symbols 的填充一致。
Path parseSvgPathData(
  String d, {
  PathFillType fillType = PathFillType.nonZero,
}) {
  final parser = _SvgPathParser(d);
  final path = parser.parse();
  path.fillType = fillType;
  return path;
}

class _SvgPathParser {
  _SvgPathParser(this._source);

  final String _source;
  int _index = 0;

  final Path _path = Path();

  double _cx = 0; // 当前点
  double _cy = 0;
  double _sx = 0; // 当前子路径起点（Z 回到这里）
  double _sy = 0;
  double _pcx = 0; // 上一个三次贝塞尔控制点（S 反射用）
  double _pcy = 0;
  double _pqx = 0; // 上一个二次贝塞尔控制点（T 反射用）
  double _pqy = 0;
  int _lastCommand = 0;

  static const int _none = -1;

  Path parse() {
    _skipSeparators();
    if (_index >= _source.length) return _path;
    var command = _readCommand();
    // 规范：path 必须以 moveto 开头。
    if (command != _M && command != _m) {
      throw FormatException(
        'SVG path must start with moveto',
        _source,
        _index,
      );
    }
    while (command != _none) {
      _runCommand(command);
      _skipSeparators();
      final next = _peekCommand();
      if (next == _none) {
        if (_index >= _source.length) break;
        // 没有新命令字母：M/m 隐式转 L/l，其余命令重复上一段。
        command = command == _M
            ? _L
            : command == _m
            ? _l
            : command;
      } else {
        command = next;
        _index++; // 吃掉命令字母
      }
    }
    return _path;
  }

  void _runCommand(int command) {
    switch (command) {
      case _M:
        _moveTo(relative: false);
      case _m:
        _moveTo(relative: true);
      case _L:
        _lineTo(relative: false);
      case _l:
        _lineTo(relative: true);
      case _H:
        _hTo(relative: false);
      case _h:
        _hTo(relative: true);
      case _V:
        _vTo(relative: false);
      case _v:
        _vTo(relative: true);
      case _C:
        _cubicTo(relative: false);
      case _c:
        _cubicTo(relative: true);
      case _S:
        _smoothCubicTo(relative: false);
      case _s:
        _smoothCubicTo(relative: true);
      case _Q:
        _quadTo(relative: false);
      case _q:
        _quadTo(relative: true);
      case _T:
        _smoothQuadTo(relative: false);
      case _t:
        _smoothQuadTo(relative: true);
      case _Z:
      case _z:
        _close();
      default:
        throw FormatException(
          'Unsupported SVG path command: ${String.fromCharCode(command)}',
          _source,
          _index,
        );
    }
    if (command != _S && command != _s && command != _C && command != _c) {
      _pcx = _cx;
      _pcy = _cy;
    }
    if (command != _T && command != _t && command != _Q && command != _q) {
      _pqx = _cx;
      _pqy = _cy;
    }
    _lastCommand = command;
  }

  void _moveTo({required bool relative}) {
    final x = _number();
    final y = _number();
    _cx = relative ? _cx + x : x;
    _cy = relative ? _cy + y : y;
    _path.moveTo(_cx, _cy);
    _sx = _cx;
    _sy = _cy;
  }

  void _lineTo({required bool relative}) {
    final x = _number();
    final y = _number();
    _cx = relative ? _cx + x : x;
    _cy = relative ? _cy + y : y;
    _path.lineTo(_cx, _cy);
  }

  void _hTo({required bool relative}) {
    final x = _number();
    _cx = relative ? _cx + x : x;
    _path.lineTo(_cx, _cy);
  }

  void _vTo({required bool relative}) {
    final y = _number();
    _cy = relative ? _cy + y : y;
    _path.lineTo(_cx, _cy);
  }

  void _cubicTo({required bool relative}) {
    final x1 = _number();
    final y1 = _number();
    final x2 = _number();
    final y2 = _number();
    final x = _number();
    final y = _number();
    final ax1 = relative ? _cx + x1 : x1;
    final ay1 = relative ? _cy + y1 : y1;
    final ax2 = relative ? _cx + x2 : x2;
    final ay2 = relative ? _cy + y2 : y2;
    final ax = relative ? _cx + x : x;
    final ay = relative ? _cy + y : y;
    _path.cubicTo(ax1, ay1, ax2, ay2, ax, ay);
    _pcx = ax2;
    _pcy = ay2;
    _cx = ax;
    _cy = ay;
  }

  void _smoothCubicTo({required bool relative}) {
    final x2 = _number();
    final y2 = _number();
    final x = _number();
    final y = _number();
    // 第一个控制点是上一个三次控制点关于当前点的反射。
    final reflect =
        _lastCommand == _C ||
        _lastCommand == _c ||
        _lastCommand == _S ||
        _lastCommand == _s;
    final ax1 = reflect ? 2 * _cx - _pcx : _cx;
    final ay1 = reflect ? 2 * _cy - _pcy : _cy;
    final ax2 = relative ? _cx + x2 : x2;
    final ay2 = relative ? _cy + y2 : y2;
    final ax = relative ? _cx + x : x;
    final ay = relative ? _cy + y : y;
    _path.cubicTo(ax1, ay1, ax2, ay2, ax, ay);
    _pcx = ax2;
    _pcy = ay2;
    _cx = ax;
    _cy = ay;
  }

  void _quadTo({required bool relative}) {
    final x1 = _number();
    final y1 = _number();
    final x = _number();
    final y = _number();
    final ax1 = relative ? _cx + x1 : x1;
    final ay1 = relative ? _cy + y1 : y1;
    final ax = relative ? _cx + x : x;
    final ay = relative ? _cy + y : y;
    _quadToCubic(ax1, ay1, ax, ay);
    _pqx = ax1;
    _pqy = ay1;
    _cx = ax;
    _cy = ay;
  }

  void _smoothQuadTo({required bool relative}) {
    final x = _number();
    final y = _number();
    final reflect =
        _lastCommand == _Q ||
        _lastCommand == _q ||
        _lastCommand == _T ||
        _lastCommand == _t;
    final ax1 = reflect ? 2 * _cx - _pqx : _cx;
    final ay1 = reflect ? 2 * _cy - _pqy : _cy;
    final ax = relative ? _cx + x : x;
    final ay = relative ? _cy + y : y;
    _quadToCubic(ax1, ay1, ax, ay);
    _pqx = ax1;
    _pqy = ay1;
    _cx = ax;
    _cy = ay;
  }

  /// 二次贝塞尔升阶成三次：C1 = P0 + 2/3(Q-P0)，C2 = P1 + 2/3(Q-P1)。
  void _quadToCubic(double qx, double qy, double x, double y) {
    final x1 = _cx + (2.0 / 3.0) * (qx - _cx);
    final y1 = _cy + (2.0 / 3.0) * (qy - _cy);
    final x2 = x + (2.0 / 3.0) * (qx - x);
    final y2 = y + (2.0 / 3.0) * (qy - y);
    _path.cubicTo(x1, y1, x2, y2, x, y);
  }

  void _close() {
    _path.close();
    _cx = _sx;
    _cy = _sy;
  }

  // ---- 词法 ----

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
  static bool _isCommandLetter(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  void _skipSeparators() {
    while (_index < _source.length) {
      final c = _source.codeUnitAt(_index);
      if (c == 0x2C || c <= 0x20) {
        _index++;
      } else {
        break;
      }
    }
  }

  int _peekCommand() {
    if (_index >= _source.length) return _none;
    final c = _source.codeUnitAt(_index);
    return _isCommandLetter(c) ? c : _none;
  }

  int _readCommand() {
    _skipSeparators();
    if (_index >= _source.length) return _none;
    final c = _source.codeUnitAt(_index);
    if (!_isCommandLetter(c)) {
      throw FormatException('Expected SVG path command', _source, _index);
    }
    _index++;
    return c;
  }

  double _number() {
    _skipSeparators();
    final start = _index;
    if (_index < _source.length) {
      final c = _source.codeUnitAt(_index);
      if (c == 0x2B || c == 0x2D) _index++; // + -
    }
    var sawDigit = false;
    while (_index < _source.length && _isDigit(_source.codeUnitAt(_index))) {
      _index++;
      sawDigit = true;
    }
    if (_index < _source.length && _source.codeUnitAt(_index) == 0x2E) {
      _index++;
      while (_index < _source.length && _isDigit(_source.codeUnitAt(_index))) {
        _index++;
        sawDigit = true;
      }
    }
    if (!sawDigit) {
      throw FormatException('Expected number', _source, start);
    }
    // 可选指数 e/E。
    if (_index < _source.length) {
      final c = _source.codeUnitAt(_index);
      if (c == 0x65 || c == 0x45) {
        var lookahead = _index + 1;
        if (lookahead < _source.length) {
          final s = _source.codeUnitAt(lookahead);
          if (s == 0x2B || s == 0x2D) lookahead++;
        }
        if (lookahead < _source.length &&
            _isDigit(_source.codeUnitAt(lookahead))) {
          _index = lookahead;
          while (_index < _source.length &&
              _isDigit(_source.codeUnitAt(_index))) {
            _index++;
          }
        }
      }
    }
    final text = _source.substring(start, _index);
    return double.parse(text);
  }
}

// 命令字母的码元。
const int _M = 0x4D, _m = 0x6D;
const int _L = 0x4C, _l = 0x6C;
const int _H = 0x48, _h = 0x68;
const int _V = 0x56, _v = 0x76;
const int _C = 0x43, _c = 0x63;
const int _S = 0x53, _s = 0x73;
const int _Q = 0x51, _q = 0x71;
const int _T = 0x54, _t = 0x74;
const int _Z = 0x5A, _z = 0x7A;
