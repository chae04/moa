// [역할] 내 자산 하나 (예금, 적금, 파킹통장) + 입출금 내역
// - 현재 금액 = 입출금 내역 합계 (초기 금액 + 입금 − 출금). 이자는 더하지 않음
//   (이자는 utils/interest.dart가 계산해서 따로 보여 줌. 파킹통장 이자를 실제로 받으면 "예산 밖 입금"으로)
// - 이자 계산은 utils/interest.dart

// 종류, 이자 방식, 과세 유형: DB에도 이 한글 문자열 그대로 저장 (거래 유형 '수입'/'지출'과 같은 방식)
class AssetKind {
  static const deposit = '예금'; // 목돈을 한 번에 넣음
  static const installment = '적금'; // 매달 넣음 (금액은 달마다 다를 수 있음)
  static const parking = '파킹통장'; // 자유롭게 넣고 빼는 통장, 만기 없음
  static const invest = '투자'; // 증권 계좌·ISA·연금저축 등. 입금은 투자 봉투에서, 이자·만기 없음
  static const all = [deposit, installment, parking, invest];

  // 이 종류에 입금할 때 쓰는 봉투 / 만드는 거래 유형: 투자 계좌는 '투자', 나머지는 '저축'
  static String envelopeOf(String kind) => kind == invest ? '투자' : '저축';
}

class InterestType {
  static const simple = '단리'; // 원금에만 이자
  static const compound = '복리'; // 월복리: 매달 이자가 원금에 붙고, 다음 달엔 그 이자에도 이자
  static const all = [simple, compound];
}

class TaxType {
  static const normal = '일반과세'; // 이자소득세 14% + 지방소득세 1.4%
  static const free = '비과세'; // 청년도약계좌 등
  static const preferential = '세금우대'; // 농협·신협 등 조합 예탁금 (9.5%)
  static const all = [normal, free, preferential];

  // 이자에서 떼는 세율 (0.154 = 15.4%)
  static double rateOf(String taxType) => switch (taxType) {
    free => 0,
    preferential => 0.095,
    _ => 0.154,
  };
}

class AssetModel {
  final int id; // DB id. 새 자산은 아직 없으므로 0
  final String name; // 예: 청년미래적금
  final String kind; // AssetKind
  final DateTime openedAt; // 개설일
  final DateTime? maturityAt; // 만기일 (없으면 null: 파킹통장 등)
  final double? interestRate; // 연 금리(%). 모르면 null → 이자 계산 안 함
  final String interestType; // InterestType
  final String taxType; // TaxType
  final String? memo;
  final List<AssetEntryModel> entries; // 입출금 내역 (날짜 오래된 순). 새 자산은 빈 목록

  const AssetModel({
    this.id = 0,
    required this.name,
    this.kind = AssetKind.deposit,
    required this.openedAt,
    this.maturityAt,
    this.interestRate,
    this.interestType = InterestType.simple,
    this.taxType = TaxType.normal,
    this.memo,
    this.entries = const [],
  });

  // 현재 금액 = 입출금 합계
  int get balance => entries.fold(0, (sum, e) => sum + e.amount);

  // 초기 금액 = 등록할 때 이미 들어 있던 돈 (수정 폼에서 고칠 수 있음)
  int get initialAmount =>
      entries.where((e) => e.isInitial).fold(0, (sum, e) => sum + e.amount);

  // 초기 금액을 몇 번에 나눠 넣은 것으로 기록했나 (적금. 예금·파킹통장은 1)
  int get initialCount => entries.where((e) => e.isInitial).length;

  // 그 달에 입금한 적이 있는지 (적금의 "이번 달 납입" 표시용)
  bool hasDepositIn(int year, int month) =>
      entries.any((e) => e.amount > 0 && e.date.year == year && e.date.month == month);

  // 만기까지 남은 날 (오늘이 만기일이면 0, 지났으면 음수). 만기가 없으면 null
  int? daysToMaturity(DateTime today) {
    final m = maturityAt;
    if (m == null) return null;
    final t = DateTime(today.year, today.month, today.day);
    // 일광절약시간이 있는 지역에서도 날짜 차이가 정확하도록 UTC 날짜끼리 비교
    return DateTime.utc(
      m.year,
      m.month,
      m.day,
    ).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  }
}

// 입출금 내역 하나
class AssetEntryModel {
  final int id;
  final DateTime date;
  final int amount; // +입금 / −출금
  final int? transactionId; // 예산에서 가져온 입금·지출로 쓴 출금이면 연결된 거래 id
  final bool isTransfer; // 다른 자산과 옮기기한 내역 (지우면 짝 내역도 같이 지워짐)
  final bool isInitial; // 초기 금액 내역 (자산 수정 폼의 초기 금액으로 고침)
  final String sourceLabel; // 화면 표시: "저축 봉투에서", "지출 · 병원", "옮김 → 예금", "이자" 등
  // ---- 수정 폼을 채우는 데 쓰는 값 ----
  final String? memo; // 메모 (거래와 연결된 내역은 거래의 메모)
  final int? budgetCategoryId; // 예산 카테고리에서 가져온 입금이면 그 카테고리
  final String? expenseCategory; // 지출로 쓴 출금이면 지출 카테고리
  final int? peerEntryId; // 옮기기의 짝 내역
  final int? peerAssetId; // 옮기기의 상대 자산 (지워졌으면 null)
  final int? fillCategoryId; // 예산 채우기: 채운 예산 카테고리
  final String? fillEnvelope; // 예산 채우기: 채운 봉투 ('저축' / '투자')

  const AssetEntryModel({
    this.id = 0,
    required this.date,
    required this.amount,
    this.transactionId,
    this.isTransfer = false,
    this.isInitial = false,
    this.sourceLabel = '',
    this.memo,
    this.budgetCategoryId,
    this.expenseCategory,
    this.peerEntryId,
    this.peerAssetId,
    this.fillCategoryId,
    this.fillEnvelope,
  });

  // 자산에서 꺼내 예산을 채운 내역인지
  bool get isFill => fillCategoryId != null || fillEnvelope != null;
}

// 입금할 때 돈을 어디서 가져오는지
// - envelope: 이번 달 봉투 (저축 계좌는 저축 봉투, 투자 계좌는 투자 봉투) → 그 유형의 거래를 만들어 봉투에서 뺌
// - category: 예산 카테고리(자유비 등) → 저축(투자) 거래를 만들어 그 카테고리에서 뺌
// - outside: 예산과 상관없는 돈 (이자, 다른 통장에서 옮김 등) → 거래 없이 내역만
class DepositSource {
  final String type; // 'envelope' / 'category' / 'outside'
  final int? budgetCategoryId; // category일 때만

  const DepositSource._(this.type, [this.budgetCategoryId]);

  static const envelope = DepositSource._('envelope');
  static const outside = DepositSource._('outside');
  factory DepositSource.category(int id) => DepositSource._('category', id);
}

// 입출금 하나를 새로 넣거나 고칠 때의 입력값 (updateEntry가 받음)
// - deposit: source 필수 / withdraw: expenseCategory가 있으면 지출로 쓰기, 없으면 예산 밖 / transfer: toAssetId 필수
// - fill: fillCategoryId 또는 fillEnvelope 중 하나 (예산 채우기)
class AssetEntryInput {
  final String kind; // 'deposit' / 'withdraw' / 'transfer' / 'fill'
  final int assetId; // 입금·출금하는 자산 (옮기기는 보내는 자산)
  final int amount; // 0보다 큰 금액 (출금도 양수로)
  final DateTime date;
  final String? memo;
  final DepositSource? source; // deposit
  final String? expenseCategory; // withdraw
  final int? toAssetId; // transfer
  final int? fillCategoryId; // fill
  final String? fillEnvelope; // fill

  const AssetEntryInput.deposit({
    required this.assetId,
    required this.amount,
    required this.date,
    required DepositSource this.source,
    this.memo,
  }) : kind = 'deposit',
       expenseCategory = null,
       toAssetId = null,
       fillCategoryId = null,
       fillEnvelope = null;

  const AssetEntryInput.withdraw({
    required this.assetId,
    required this.amount,
    required this.date,
    this.expenseCategory,
    this.memo,
  }) : kind = 'withdraw',
       source = null,
       toAssetId = null,
       fillCategoryId = null,
       fillEnvelope = null;

  const AssetEntryInput.transfer({
    required this.assetId,
    required int this.toAssetId,
    required this.amount,
    required this.date,
    this.memo,
  }) : kind = 'transfer',
       source = null,
       expenseCategory = null,
       fillCategoryId = null,
       fillEnvelope = null;

  const AssetEntryInput.fill({
    required this.assetId,
    required this.amount,
    required this.date,
    this.fillCategoryId,
    this.fillEnvelope,
    this.memo,
  }) : kind = 'fill',
       source = null,
       expenseCategory = null,
       toAssetId = null;
}
