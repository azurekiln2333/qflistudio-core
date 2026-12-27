import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the pinned Flutter SDK renders grouped backdrops', (
    tester,
  ) async {
    final filter = ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24);
    await tester.pumpWidget(
      BackdropGroup(
        child: Column(
          children: [
            for (var i = 0; i < 2; i++)
              ClipRect(
                child: BackdropFilter.grouped(
                  filter: filter,
                  child: const SizedBox.square(dimension: 24),
                ),
              ),
          ],
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
