import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:screenguard/theme/app_theme.dart';
import 'package:screenguard/ui/adaptive.dart';
import 'package:screenguard/widgets/app_section.dart';

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    );
  }

  testWidgets('pulling down lowers, enlarges, and centers header without RefreshIndicator',
      (tester) async {
    var refreshed = 0;

    await tester.pumpWidget(
      wrap(
        AppScrollView(
          onRefresh: () async {
            refreshed++;
          },
          header: const AppPageHeader(
            title: 'Focus',
            subtitle: 'Pick a mode',
          ),
          children: const [
            SizedBox(height: 24),
            Text('Body anchor'),
          ],
        ),
      ),
    );

    expect(find.byType(RefreshIndicator), findsNothing);

    final initialTitleRect = tester.getRect(find.text('Focus'));
    final initialSubtitleRect = tester.getRect(find.text('Pick a mode'));
    final initialBodyTop = tester.getTopLeft(find.text('Body anchor')).dy;
    final initialFontSize =
        tester.widget<Text>(find.text('Focus')).style!.fontSize!;
    final viewCenterX = tester.getCenter(find.byType(AppScrollView)).dx;

    // Pull down at the top via trackpad/touch drag.
    final gesture = await tester.startGesture(const Offset(400, 300));
    await gesture.moveBy(const Offset(0, 220));
    await tester.pump();

    final expandedTitleRect = tester.getRect(find.text('Focus'));
    final expandedSubtitleRect = tester.getRect(find.text('Pick a mode'));
    final expandedBodyTop = tester.getTopLeft(find.text('Body anchor')).dy;
    final expandedFontSize =
        tester.widget<Text>(find.text('Focus')).style!.fontSize!;

    expect(expandedBodyTop, greaterThan(initialBodyTop + 30));
    expect(expandedTitleRect.top, greaterThan(initialTitleRect.top + 20));
    expect(expandedFontSize, greaterThan(initialFontSize));
    expect(expandedTitleRect.center.dx, closeTo(viewCenterX, 1.0));
    expect(expandedSubtitleRect.center.dx, closeTo(viewCenterX, 1.0));
    expect(expandedTitleRect.center.dx, greaterThan(initialTitleRect.center.dx));
    expect(
      expandedSubtitleRect.center.dx,
      greaterThan(initialSubtitleRect.center.dx),
    );

    // Release: silent refresh triggers and header springs back.
    await gesture.up();
    await tester.pumpAndSettle();

    expect(refreshed, 1);
    expect(tester.getTopLeft(find.text('Body anchor')).dy, closeTo(initialBodyTop, 0.5));
    expect(
      tester.widget<Text>(find.text('Focus')).style!.fontSize,
      closeTo(initialFontSize, 0.5),
    );
  });

  testWidgets('mouse wheel scroll up at top expands header and springs back',
      (tester) async {
    await tester.pumpWidget(
      wrap(
        AppScrollView(
          header: AppPageHeader(
            title: 'Today',
            subtitle: 'Good morning',
            actions: [
              OutlinedButton(
                onPressed: () {},
                child: const Text('Edit daily goal'),
              ),
            ],
          ),
          children: const [
            SizedBox(height: 24),
            Text('Body anchor'),
          ],
        ),
      ),
    );

    final initialTitleRect = tester.getRect(find.text('Today'));
    final initialBodyTop = tester.getTopLeft(find.text('Body anchor')).dy;

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(const Offset(400, 300)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -260)));
    await tester.pump();

    final expandedTitleRect = tester.getRect(find.text('Today'));
    final actionsRect = tester.getRect(find.text('Edit daily goal'));
    final expandedBodyTop = tester.getTopLeft(find.text('Body anchor')).dy;
    final viewCenterX = tester.getCenter(find.byType(AppScrollView)).dx;

    expect(expandedBodyTop, greaterThan(initialBodyTop + 30));
    expect(expandedTitleRect.top, greaterThan(initialTitleRect.top + 20));
    expect(expandedTitleRect.center.dx, closeTo(viewCenterX, 1.0));
    expect(expandedTitleRect.overlaps(actionsRect), isFalse);

    // Wheel release timer fires and springs back.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('Body anchor')).dy, closeTo(initialBodyTop, 0.5));
  });
}
