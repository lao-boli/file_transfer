import 'package:file_transfer/theme/app_color_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('按照 theme-colors 算法生成 50 到 950 色阶', () {
    final palette = AppColorPalette.fromSeed(const Color(0xFF006BE6));

    expect(palette[50], const Color(0xFFF2F8FE));
    expect(palette[100], const Color(0xFFE6F0FD));
    expect(palette[200], const Color(0xFFBFDAF9));
    expect(palette[300], const Color(0xFF99C4F5));
    expect(palette[400], const Color(0xFF4D97EE));
    expect(palette[500], const Color(0xFF006BE6));
    expect(palette[600], const Color(0xFF0060CF));
    expect(palette[700], const Color(0xFF00408A));
    expect(palette[800], const Color(0xFF003068));
    expect(palette[900], const Color(0xFF002045));
    expect(palette[950], const Color(0xFF00152E));
  });
}
