// [역할] 에러 → 사용자에게 보여 줄 한글 메시지
// - 규칙 위반(AppException: 합계 100, 홈 표시 최대 5개 등)이면 그 문구를 그대로 사용
// - 그 밖(코드 버그, 파일 읽기 실패 등)은 화면이 넘겨준 기본 문구(fallback)
// - 스낵바를 띄울지는 화면이 정한다. (이 함수는 문장만 만든다)

import 'package:moa/data/app_exception.dart';

String errorMessage(Object error, String fallback) =>
    error is AppException ? error.message : fallback;
