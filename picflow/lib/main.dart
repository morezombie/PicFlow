import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'home.dart';
import 'parser.dart';
import 'common_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    const decoder = MethodChannel('local.picflow/text');
    documents.decodeLegacy = (bytes, charset) async {
      try {
        return await decoder.invokeMethod<String>(
            'decode', {'charset': charset, 'bytes': bytes});
      } on PlatformException {
        return null;
      } on MissingPluginException {
        return null;
      }
    };
  }
  runApp(const PicFlow());
}

class PicFlow extends StatelessWidget {
  const PicFlow({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '图流',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(
            seedColor: mint,
            brightness: Brightness.dark,
            primary: mint,
            surface: panel),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                backgroundColor: mint,
                foregroundColor: const Color(0xff211b49),
                minimumSize: const Size(48, 48),
                textStyle:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15)))),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 46),
                side: const BorderSide(color: Color(0xff42415c)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15)))),
        dividerColor: const Color(0xff303041),
        appBarTheme: const AppBarTheme(
            titleTextStyle: TextStyle(
                fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent),
        inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: panel,
            border: OutlineInputBorder(
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.circular(16)),
            focusedBorder: OutlineInputBorder(
                borderSide: const BorderSide(color: mint),
                borderRadius: BorderRadius.circular(16))),
        bottomSheetTheme: const BottomSheetThemeData(
            backgroundColor: Color(0xff181822),
            surfaceTintColor: Colors.transparent,
            showDragHandle: true),
      ),
      home: const Home());
}
