import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raksha/Home/home.dart';
import 'package:raksha/pages/profile.dart';
import 'package:raksha/utils/circular_reveal_route.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Profile icon opens ProfilePage with circular reveal from icon center and reverses on back',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: HomePage(),
      ),
    );
    await tester.pumpAndSettle();

    final profileIconFinder = find.byIcon(Icons.person_outline);
    expect(profileIconFinder, findsOneWidget);

    final iconCenter = tester.getCenter(profileIconFinder);

    await tester.tap(profileIconFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // CircularRevealPageRoute and ClipPath are active mid-transition.
    expect(find.byType(ProfilePage), findsOneWidget);
    final clipPath = tester.widget<ClipPath>(
      find.ancestor(
        of: find.byType(ProfilePage),
        matching: find.byType(ClipPath),
      ).first,
    );
    final clipper = clipPath.clipper as CircularRevealClipper;
    expect(clipper.center.dx, closeTo(iconCenter.dx, 1.0));
    expect(clipper.center.dy, closeTo(iconCenter.dy, 1.0));
    expect(clipper.fraction, greaterThan(0.0));
    expect(clipper.fraction, lessThan(1.0));

    // Complete forward animation (~650 ms total).
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);

    // Tap back button on ProfilePage to trigger reverse circular reveal.
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final reverseClipPath = tester.widget<ClipPath>(
      find.ancestor(
        of: find.byType(ProfilePage),
        matching: find.byType(ClipPath),
      ).first,
    );
    final reverseClipper = reverseClipPath.clipper as CircularRevealClipper;
    expect(reverseClipper.fraction, greaterThan(0.0));
    expect(reverseClipper.fraction, lessThan(1.0));

    // Complete reverse animation; ProfilePage is popped and HomePage remains.
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
  });
}
