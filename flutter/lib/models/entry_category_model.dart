// [역할] 수입·지출 카테고리 하나 (월급, 식비 등. 거래의 category 칸에 들어가는 이름 목록)
// - 예산 카테고리(BudgetCategoryModel: 생활비, 자유비)와 다른 것: 이건 "무엇에 썼나/어디서 벌었나" 분류
// - entry_categories 테이블에서 관리 (추가·이름 변경·삭제 가능)

class EntryCategoryModel {
  final int id;
  final String kind; // '수입' 또는 '지출'
  final String name;

  const EntryCategoryModel({required this.id, required this.kind, required this.name});
}
