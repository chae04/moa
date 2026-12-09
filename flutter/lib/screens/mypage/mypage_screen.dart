// [역할] 마이페이지
// - 예산 설정, 예산 카테고리 관리, 수입·지출 카테고리 관리
// - 백업 내보내기/가져오기 (데이터가 이 기기에만 있으므로)
// - 개인정보처리방침

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/screens/shell_screen.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/screens/budget/budget_form_screen.dart';
import 'package:moa/screens/budget/budget_category_screen.dart';
import 'package:moa/screens/budget/entry_category_screen.dart';
import 'package:moa/screens/mypage/privacy_policy_screen.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class MypageScreen extends StatefulWidget {
  const MypageScreen({super.key});

  @override
  State<MypageScreen> createState() => _MypageScreenState();
}

class _MypageScreenState extends State<MypageScreen> {
  // ---- 백업 ----

  // 모든 데이터를 JSON 파일로 만들어 공유 시트로 내보내기 (파일 앱·드라이브·카톡 나에게 등으로 저장)
  Future<void> _exportBackup() async {
    try {
      final json = await AppRepositories.backup.exportJson();
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      // 임시 폴더에 파일을 만든 뒤 공유 (공유가 끝나면 OS가 정리)
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/moa_backup_$stamp.json');
      await file.writeAsString(json);

      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?; // 아이패드 공유 시트 위치 (아이폰에서는 무시됨)
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          subject: 'Moa 백업 $stamp',
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '백업 파일을 만들지 못했어요.'))));
    }
  }

  // 백업 파일을 골라서 지금 데이터를 통째로 교체
  Future<void> _importBackup() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('백업 가져오기'),
        content: Text('지금 이 기기에 있는 데이터가 모두 지워지고\n백업 파일의 내용으로 바뀝니다.\n계속할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('취소')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('가져오기', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty) return; // 고르지 않고 닫음
      final json = await files.first.xFile.readAsString();
      await AppRepositories.backup.importJson(json);

      if (!mounted) return;
      // 모든 화면이 새 데이터를 다시 읽도록 홈부터 새로 시작
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => ShellScreen()),
        (route) => false,
      );
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('백업을 가져왔어요.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '백업을 가져오지 못했어요.'))));
    }
  }

  Widget _buildMenuItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    return ListTile(
      leading: Icon(icon, color: color ?? primaryColor),
      title: Text(label, style: TextStyle(color: color)),
      trailing: Icon(Icons.chevron_right, color: Colors.grey),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 메뉴가 늘어도 작은 화면에서 잘리지 않게 스크롤
      body: ListView(
        padding: const EdgeInsets.only(left: 24.0, right: 24.0, top: 100.0, bottom: 24.0),
        children: [
          Text(
            '마이페이지',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: 32),

          // 메뉴 리스트
          _buildMenuItem(
            icon: Icons.account_balance_wallet,
            label: '예산 설정',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => BudgetFormScreen()),
              );
            },
          ),
          _buildMenuItem(
            icon: Icons.category_outlined,
            label: '예산 카테고리 관리',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => BudgetCategoryScreen()),
              );
            },
          ),
          // 수입·지출 카테고리 관리
          _buildMenuItem(
            icon: Icons.sell_outlined,
            label: '수입·지출 카테고리 관리',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => EntryCategoryScreen()),
              );
            },
          ),
          Divider(),

          // 백업 (폰을 바꾸거나 앱을 지우면 데이터가 사라지므로)
          _buildMenuItem(icon: Icons.upload_file, label: '백업 내보내기', onTap: _exportBackup),
          _buildMenuItem(icon: Icons.download, label: '백업 가져오기', onTap: _importBackup),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              '데이터는 이 기기에만 저장돼요. 앱을 지우거나 기기를 바꾸기 전에 백업을 내보내 두세요.',
              style: TextStyle(fontSize: 12, color: Colors.grey[500]),
            ),
          ),
          Divider(),
          _buildMenuItem(
            icon: Icons.privacy_tip_outlined,
            label: '개인정보처리방침',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => PrivacyPolicyScreen()),
              );
            },
          ),
        ],
      ),
    );
  }
}
