// [역할] 앱 첫 실행 화면: 예산 비율 설정
// - 기본 카테고리(생활비, 자유비) + 저축·투자 비율을 입력받아 폰 안 DB에 저장한 뒤 홈으로

import 'package:flutter/material.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/screens/shell_screen.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/constants/styles.dart';
import 'package:moa/utils/error_message.dart';

class InitialSetupScreen extends StatefulWidget {
  const InitialSetupScreen({super.key});

  @override
  State<InitialSetupScreen> createState() => _InitialSetupScreenState();
}

class _InitialSetupScreenState extends State<InitialSetupScreen> {
  bool isLoading = false;

  // 기본 카테고리 하드코딩
  final List<Map<String, dynamic>> categories = [
    {'name': '생활비', 'ratio': 0, 'includeInDaily': true},
    {'name': '자유비', 'ratio': 0, 'includeInDaily': false},
  ];

  Map<String, TextEditingController> controllers = {};
  Map<String, bool> includeInDaily = {};
  int savingRatio = 0;
  int investRatio = 0;
  final savingRatioController = TextEditingController();
  final investRatioController = TextEditingController();

  @override
  void initState() {
    super.initState();
    for (var c in categories) {
      controllers[c['name']] = TextEditingController();
      includeInDaily[c['name']] = c['includeInDaily'];
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(40.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 24.0),
              child: Text(
                '예산 비율 설정',
                style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
              ),
            ),

            // 카테고리별 비율 입력
            Column(
              children: [
                Row(
                  children: [
                    Expanded(child: SizedBox()),
                    Text('일일 예산', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
                SizedBox(height: 8),
                ...categories.map((category) {
                  return Padding(
                    padding: EdgeInsets.only(bottom: 15),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: controllers[category['name']],
                            decoration: inputDecoration('${category['name']} (%)'),
                            keyboardType: TextInputType.number,
                            onChanged: (value) {
                              setState(() {
                                category['ratio'] = int.tryParse(value) ?? 0;
                              });
                            },
                          ),
                        ),
                        Checkbox(
                          value: includeInDaily[category['name']] ?? false,
                          activeColor: primaryColor,
                          onChanged: (value) {
                            setState(() {
                              includeInDaily[category['name']] = value!;
                            });
                          },
                        ),
                      ],
                    ),
                  );
                }),
                Divider(color: Colors.grey[200]),
                SizedBox(height: 12),
                Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: savingRatioController,
                          decoration: inputDecoration('저축 (%)'),
                          keyboardType: TextInputType.number,
                          onChanged: (value) {
                            setState(() {
                              savingRatio = int.tryParse(value) ?? 0;
                            });
                          },
                        ),
                      ),
                      SizedBox(width: 40),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: investRatioController,
                          decoration: inputDecoration('투자 (%)'),
                          keyboardType: TextInputType.number,
                          onChanged: (value) {
                            setState(() {
                              investRatio = int.tryParse(value) ?? 0;
                            });
                          },
                        ),
                      ),
                      SizedBox(width: 40),
                    ],
                  ),
                ),
              ],
            ),

            // 버튼
            Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: isLoading
                        ? null
                        : () async {
                            final totalRatio =
                                categories.fold(
                                  0,
                                  (sum, c) => sum + (c['ratio'] as int),
                                ) +
                                savingRatio +
                                investRatio;

                            if (totalRatio != 100) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('비율 합계가 100%가 되어야 합니다. 현재: $totalRatio'),
                                ),
                              );
                              return;
                            }

                            setState(() => isLoading = true);
                            try {
                              // 폰 안 DB에 기본 카테고리 + 이번 달 비율 저장 (하나의 트랜잭션)
                              await AppRepositories.setup.createInitial(
                                categories: categories
                                    .map(
                                      (c) => (
                                        name: c['name'] as String,
                                        // 체크 상태는 categories가 아니라 includeInDaily 맵에 저장되어 있음
                                        includeInDaily:
                                            includeInDaily[c['name']] ?? false,
                                        ratio: c['ratio'] as int,
                                      ),
                                    )
                                    .toList(),
                                savingRatio: savingRatio,
                                investRatio: investRatio,
                              );
                              if (!context.mounted) return;
                              // 설정 끝 → 홈. 이전 화면이 없으므로 스택을 홈으로 교체
                              Navigator.pushAndRemoveUntil(
                                context,
                                MaterialPageRoute(builder: (context) => ShellScreen()),
                                (route) => false,
                              );
                            } catch (e) {
                              // 규칙 위반(이름 10자 초과 등)이면 그 문구, 아니면 기본 문구
                              final message = errorMessage(e, '저장에 실패했어요.');
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text(message)));
                              if (mounted) setState(() => isLoading = false);
                            }
                          },
                    child: isLoading
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Text('시작하기'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
