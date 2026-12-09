// [역할] 개인정보처리방침 화면 (마이페이지 → 개인정보처리방침)
// - Moa는 서버·로그인·광고·분석 도구가 없고, 모든 데이터가 기기 안에만 저장된다는 내용
// - 스토어에 출시하려면 같은 내용을 웹 주소(URL)로도 올려야 한다 (앱 안 화면만으로는 부족)
// - 내용을 바꾸면 아래 _effectiveDate(시행일)도 같이 바꾸기

import 'package:flutter/material.dart';
import 'package:moa/constants/colors.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const _effectiveDate = '2026년 12월 9일';

  // (제목, 본문) 목록. 화면은 이 목록을 순서대로 그린다
  static const List<(String, String)> _sections = [
    ('1. 수집하는 개인정보', 'Moa는 회원가입이나 로그인이 없으며, 이름·이메일·전화번호 등 개인을 알아볼 수 있는 정보를 수집하지 않습니다.'),
    (
      '2. 앱에 입력하는 정보와 저장 위치',
      '수입·지출 거래, 예산 비율, 카테고리, 자산(적금·예금 등) 정보처럼 사용자가 직접 입력한 내용은 '
          '사용자의 기기 안에만 저장됩니다. 이 정보는 개발자나 다른 서버로 전송되지 않으며, '
          '개발자도 이 정보를 볼 수 없습니다.',
    ),
    (
      '3. 백업 파일',
      '"백업 내보내기"를 누르면 입력한 정보가 담긴 파일이 만들어지고, 사용자가 고른 곳(파일 앱, 클라우드, 메신저 등)에 저장됩니다. '
          '이 파일을 어디에 보관하고 누구와 공유할지는 사용자가 결정하며, 저장한 곳의 서비스 정책을 따릅니다. '
          '백업 파일에는 가계부 내용이 그대로 들어 있으니 안전한 곳에 보관해 주세요.',
    ),
    (
      '4. 제3자 제공 및 외부 서비스',
      'Moa는 정보를 제3자에게 제공하지 않습니다. 광고, 사용 통계(분석), 오류 수집 등 외부 서비스를 사용하지 않습니다.',
    ),
    (
      '5. 접근 권한',
      'Moa는 카메라, 위치, 연락처 등 기기 권한을 요청하지 않습니다. '
          '백업 파일을 가져올 때만 사용자가 직접 고른 파일을 읽습니다.',
    ),
    (
      '6. 정보의 보관과 삭제',
      '정보는 사용자가 앱을 삭제할 때까지 기기에 보관됩니다. 앱을 삭제하면 기기 안의 정보도 함께 삭제되며, '
          '개발자가 따로 보관하는 사본은 없으므로 복구할 수 없습니다. '
          '기기 자체의 백업(iCloud 백업 등)에는 기기 설정에 따라 앱 데이터가 포함될 수 있습니다.',
    ),
    ('7. 방침의 변경', '이 방침이 바뀌면 앱 업데이트를 통해 이 화면에 알리고, 아래 시행일을 고칩니다.'),
    ('8. 문의', '개인정보 관련 문의는 앱스토어의 앱 정보 페이지에 있는 개발자 연락처로 보내 주세요.'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('개인정보처리방침', style: TextStyle(fontSize: 17))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
        children: [
          Text(
            'Moa(이하 "앱")는 사용자의 개인정보를 소중히 여기며, 아래와 같이 처리합니다.',
            style: TextStyle(fontSize: 14, height: 1.6),
          ),
          SizedBox(height: 24),
          for (final (title, body) in _sections) ...[
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: primaryColor,
              ),
            ),
            SizedBox(height: 8),
            Text(
              body,
              style: TextStyle(fontSize: 14, height: 1.6, color: Colors.grey[800]),
            ),
            SizedBox(height: 24),
          ],
          Text(
            '시행일: $_effectiveDate',
            style: TextStyle(fontSize: 13, color: Colors.grey[600]),
          ),
        ],
      ),
    );
  }
}
