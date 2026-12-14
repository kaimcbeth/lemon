import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/library.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/soulseek_sign_in.dart';

class _Settings extends LibraryStore {
  final Map<String, String> values = {};
  @override
  String? getSetting(String key) => values[key];
  @override
  void setSetting(String key, String value) => values[key] = value;
}

void main() {
  Future<(SoulseekClient, _Settings)> show(WidgetTester t, {double width = 440}) async {
    final client = SoulseekClient(ShareIndex());
    final lib = _Settings();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: width, child: SoulseekSignIn(client: client, library: lib))),
      ),
    ));
    return (client, lib);
  }

  testWidgets('new users start on Create an account, with the password asked twice', (t) async {
    await show(t);
    expect(find.text('Choose a username'), findsOneWidget);
    expect(find.text('Type the password again'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Create account'), findsOneWidget);
  });

  testWidgets('mismatched passwords are caught before anything is sent', (t) async {
    final (client, lib) = await show(t);
    await t.enterText(find.widgetWithText(TextField, 'Choose a username'), 'lemonhead');
    await t.enterText(find.widgetWithText(TextField, 'Choose a password'), 'one');
    await t.enterText(find.widgetWithText(TextField, 'Type the password again'), 'two');
    await t.tap(find.text('Create account'));
    await t.pump();
    expect(find.text("The two passwords don't match."), findsOneWidget);
    expect(client.state, SlskState.disconnected);
    expect(lib.values, isEmpty);
  });

  testWidgets('switching to an existing account hides the second password box', (t) async {
    await show(t);
    await t.tap(find.text('I have an account'));
    await t.pump();
    expect(find.text('Type the password again'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
  });

  testWidgets('fits on a phone', (t) async {
    await show(t, width: 330);
    expect(t.takeException(), isNull);
  });
}
