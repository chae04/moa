// [역할] 거래 데이터 모델
// - 자동 거래(2026-12-09 전에 수입을 넣을 때 비율대로 만들어진 저축·투자)는 sourceTransactionId가 있다.
// - 자산 탭의 자산 입출금으로 만든 거래는 assetName이 있다 (수정은 자산 탭에서)

class TransactionModel {
  final int id; // DB id. 새 거래를 만들 때는 아직 없으므로 0
  String title;
  int amount;
  String type; // 수입 / 지출 / 저축 / 투자
  String category; // 저축·투자는 유형 이름으로 채워짐
  int? budgetCategoryId; // 지출·저축·투자만 사용, 수입은 null (? : null 허용)
  final String? budgetCategoryName; // 조회할 때만 채움 (삭제된 카테고리 이름도 표시 가능)
  DateTime date;
  String? memo;
  final int? sourceTransactionId; // 자동 거래면 원본 수입의 id, 아니면 null
  // 예산 카테고리 대신 가져온 곳: '저축' / '투자'(봉투), '자산'(자산 출금). 이때 budgetCategoryId는 null
  String? fundSource;
  final String? assetName; // 자산 입출금 거래면 그 자산 이름 (조회할 때만 채움)
  final String? assetKind; // 그 자산의 종류 (예금/적금/파킹통장/투자). 투자 계좌 출금은 홈의 투자 합계에서 뺌
  final DateTime? createdAt; // 입력한 때 (조회할 때만 채움). 예산 반영 달 계산에 씀

  TransactionModel({
    this.id = 0, // 새 거래는 생략 가능
    required this.title,
    required this.amount,
    required this.type,
    required this.category,
    this.budgetCategoryId, // null 가능
    this.budgetCategoryName,
    required this.date,
    this.memo,
    this.sourceTransactionId,
    this.fundSource,
    this.assetName,
    this.assetKind,
    this.createdAt,
  });

  // 예산에 반영되는 달 (날짜의 달과 입력한 달 중 이른 달). 미래 날짜로 미리 넣은 거래는 입력한 달
  // 날짜의 달과 다를 때만 값이 있음 (같으면 null → 화면에 따로 안 보여 줌)
  DateTime? get budgetMonthIfDifferent {
    final created = createdAt;
    if (created == null) return null;
    final byDate = DateTime(date.year, date.month);
    final byCreated = DateTime(created.year, created.month);
    return byCreated.isBefore(byDate) ? byCreated : null;
  }

  // 자동 거래 여부 (수정할 수 없으므로 화면에서 수정 버튼을 숨기는 데 사용)
  bool get isAuto => sourceTransactionId != null;

  // 자산 입출금 거래 여부 (수정은 자산 탭에서 → 거래 목록에서는 수정 버튼 숨김)
  bool get isAssetLinked => assetName != null;

  // 수정 불가 (자동 거래 또는 자산 입출금 거래)
  bool get isLocked => isAuto || isAssetLinked;

  // 화면에 보여 줄 출처: "자유비", "저축 봉투에서", "청년미래적금에서"
  String? get sourceLabel => switch (fundSource) {
    '자산' => '${assetName ?? '자산'}에서',
    null => budgetCategoryName,
    _ => '$fundSource 봉투에서',
  };
}
