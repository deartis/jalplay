import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jalplay/widgets/click_wheel.dart';

void main() {
  group('ClickWheel', () {
    testWidgets('triggers sector callbacks and center press/long-press',
        (tester) async {
      int menuCount = 0;
      int playPauseCount = 0;
      int rewindCount = 0;
      int fastForwardCount = 0;
      int centerCount = 0;
      int centerLongPressCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                height: 240,
                child: ClickWheel(
                  onMenu: () => menuCount++,
                  onPlayPause: () => playPauseCount++,
                  onRewind: () => rewindCount++,
                  onFastForward: () => fastForwardCount++,
                  onCenterPress: () => centerCount++,
                  onCenterLongPress: () => centerLongPressCount++,
                ),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(ClickWheel));

      await tester.tapAt(center + const Offset(0, -85)); // Top (MENU)
      await tester.pump();
      expect(menuCount, equals(1));

      await tester.tapAt(center + const Offset(0, 85)); // Bottom (Play/Pause)
      await tester.pump();
      expect(playPauseCount, equals(1));

      await tester.tapAt(center + const Offset(-85, 0)); // Left (Rewind)
      await tester.pump();
      expect(rewindCount, equals(1));

      await tester.tapAt(center + const Offset(85, 0)); // Right (FastForward)
      await tester.pump();
      expect(fastForwardCount, equals(1));

      await tester.tapAt(center); // Center tap
      await tester.pump();
      expect(centerCount, equals(1));

      // Long press center should trigger long press, not tap
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 700));
      await gesture.up();
      await tester.pump();

      expect(centerLongPressCount, equals(1));
      expect(centerCount, equals(1));
    });

    testWidgets('shouldRepaint returns true when theme colors change',
        (tester) async {
      Widget buildWheel(Color labelColor, List<Color> wheelColors) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: ClickWheel(
                labelColor: labelColor,
                wheelGradientColors: wheelColors,
                centerButtonGradientColors: const [Colors.white, Colors.grey],
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(
        buildWheel(Colors.blue, const [Colors.white, Colors.grey]),
      );
      final firstPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(ClickWheel),
          matching: find.byType(CustomPaint),
        ),
      );
      final firstPainter = firstPaint.painter!;

      await tester.pumpWidget(
        buildWheel(Colors.red, const [Colors.black, Colors.black54]),
      );
      final secondPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(ClickWheel),
          matching: find.byType(CustomPaint),
        ),
      );
      final secondPainter = secondPaint.painter!;

      expect(secondPainter.shouldRepaint(firstPainter), isTrue);
    });
  });
}
