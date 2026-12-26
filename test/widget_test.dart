import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cctv/main.dart';

void main() {
  testWidgets('home retains record/upload and removes CCTV stream input', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('Rekam'), findsOneWidget);
    expect(find.text('Upload'), findsOneWidget);
    expect(find.text('Masukkan URL video .m3u8'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });
}
