// [역할] "규칙 위반" 에러
// - 저장소(Local*Repository)는 규칙(합계 100, 홈 표시 최대 5개 등)을 어기면 이 에러를 던진다.
// - message는 사용자에게 그대로 보여 줄 한글 문구 (server/의 ApiException 문구와 같음)
// - 화면에서는 utils/error_message.dart의 errorMessage(e, ...)가 이 message를 꺼내 준다.

class AppException implements Exception {
  final String message;

  const AppException(this.message);

  @override
  String toString() => message; // 디버깅 출력에서도 문구가 바로 보이게
}
