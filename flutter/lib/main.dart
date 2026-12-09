// [역할] 앱 시작점
// - 앱에 필요한 초기화(날짜 포맷)를 한 뒤 앱을 실행한다.
// - 시작 화면: 첫 실행 설정을 마쳤으면 홈(ShellScreen), 아니면 예산 비율 설정(InitialSetupScreen)
// - 앱 전체 테마(색, 버튼, 입력칸 스타일)를 정한다.

import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/screens/setup/initial_setup_screen.dart';
import 'package:moa/screens/shell_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ko_KR');

  // 카테고리가 하나라도 있으면 첫 실행 설정을 마친 것
  final ready = await AppRepositories.setup.isSetUp();
  runApp(MyApp(startScreen: ready ? const ShellScreen() : const InitialSetupScreen()));
}

class MyApp extends StatelessWidget {
  final Widget startScreen; // main()에서 정한 시작 화면
  const MyApp({super.key, required this.startScreen});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Moa', // 안드로이드 최근 앱 목록 등에 보이는 이름
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: primaryColor,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: backColor,
        appBarTheme: AppBarTheme(
          backgroundColor: backColor,
          foregroundColor: primaryColor,
          elevation: 0,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: primaryColor,
            foregroundColor: backColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: primaryColor),
          ),
          labelStyle: TextStyle(color: textColor),
          floatingLabelStyle: TextStyle(color: primaryColor),
        ),
      ),

      // 모든 화면 공통: 입력칸·버튼이 아닌 빈 곳을 누르면 키보드를 내림
      // - translucent: 빈 곳을 눌러도 이 감지기가 받음. 버튼·입력칸을 누르면 그쪽이 먼저 받아서 여기는 실행 안 됨
      builder: (context, child) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: child,
      ),

      // 앱 시작 화면 (main()에서 정함). 이후 화면 이동은 각 화면에서 Navigator로 처리
      home: startScreen,
    );
  }
}
