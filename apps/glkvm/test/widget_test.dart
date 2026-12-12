import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glkvm/src/connect_page.dart';

void main() {
  testWidgets('connect page validates host and renders fields', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: ConnectPage(initialHost: '', initialUser: 'admin'),
      ),
    );

    expect(find.text('GLKVM for Linux'), findsOneWidget);
    expect(find.byKey(const Key('host-field')), findsOneWidget);
    expect(find.byKey(const Key('user-field')), findsOneWidget);
    expect(find.byKey(const Key('password-field')), findsOneWidget);

    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    expect(find.text('Enter the device IP or hostname'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('host-field')), 'bad host');
    await tester.tap(find.byKey(const Key('connect-button')));
    await tester.pump();
    expect(find.text('Host cannot contain spaces'), findsOneWidget);
  });
}
