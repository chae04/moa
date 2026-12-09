// [역할] 예산 카테고리 데이터 모델 (생활비, 자유비 등 "어느 봉투에서 쓰나")
// - 삭제된 카테고리는 목록에서 빠지므로 isDeleted 필드가 없다.

class BudgetCategoryModel {
  final int id;
  String name;
  int orderIndex; // 표시 순서 (작을수록 위)
  bool includeInDaily; // 일일 추천 예산에 포함
  bool showOnHome; // 홈 예산 봉투에 표시

  BudgetCategoryModel({
    required this.id,
    required this.name,
    required this.orderIndex,
    required this.includeInDaily,
    required this.showOnHome,
  });
}
