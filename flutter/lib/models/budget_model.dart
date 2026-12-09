// [역할] 예산 비율 묶음 모델 (적용 시작 월 하나 = 묶음 하나)
// - 금액(amount)은 홈에서 그 달 수입 × 비율로 계산하므로 저장하지 않는다.

class BudgetModel {
  final String? applyFrom; // 적용 시작 월 "YYYY-MM". 비율을 한 번도 저장 안 했으면 null
  int savingRatio; // 저축 비율
  int investRatio; // 투자 비율
  List<CategoryRatio> categories; // 카테고리별 비율

  BudgetModel({
    this.applyFrom, // nullable이라 required가 아님
    required this.savingRatio,
    required this.investRatio,
    required this.categories,
  });
}

// 카테고리 하나의 비율
class CategoryRatio {
  final int categoryId;
  final String name; // 화면 표시용 (저장할 때는 categoryId만 씀)
  int ratio;

  CategoryRatio({required this.categoryId, required this.name, required this.ratio});
}
