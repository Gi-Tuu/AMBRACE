import 'package:ai_companion/features/settings/llm_capabilities_editor.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'connection overrides preserve unrelated values and support automatic reset',
      (tester) async {
    var value = <String, dynamic>{
      'temperature': false,
      'max_output_tokens': 5000
    };
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: SingleChildScrollView(
              child: StatefulBuilder(
        builder: (context, setState) => LlmCapabilitiesEditor(
          value: value,
          onChanged: (updated) => setState(() => value = updated),
        ),
      ))),
    ));
    await tester.tap(find.text('Connection compatibility'));
    await tester.pumpAndSettle();
    final format = find.byType(DropdownButtonFormField<String>).first;
    await tester.tap(format);
    await tester.pumpAndSettle();
    await tester.tap(find.text('enable_thinking').last);
    await tester.pumpAndSettle();
    expect(value, {
      'temperature': false,
      'max_output_tokens': 5000,
      'thinking_format': 'enable_thinking'
    });
    await tester.tap(format);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Automatic').last);
    await tester.pumpAndSettle();
    expect(value, {'temperature': false, 'max_output_tokens': 5000});
  });
}
