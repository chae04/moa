// [역할] 폰 안에 저장하는 로컬 DB (drift = SQLite를 Dart 코드로 다루는 라이브러리)
// - 서버 MySQL 테이블(server/db/schema.sql)을 옮기되, 로그인이 없으므로 회원(users) 테이블과 user_id가 없다.
// - 테이블은 클래스로 정의하고, `dart run build_runner build`가 app_database.g.dart(실제 SQL·데이터 클래스)를 만든다.
//   → JPA 엔티티처럼 "클래스 = 테이블, getter = 칸"으로 읽으면 된다.
// - 서버와 다른 점 (로컬은 기존 데이터가 없어서 처음부터 바로잡음)
//   1) 비율: 묶음(ratio_sets) + 항목(ratio_items)으로 정규화. 서버는 저축·투자 비율을 카테고리 행마다 반복 저장함
//   2) 자동 거래: source_transaction_id에 외래키 + ON DELETE CASCADE → 수입을 지우면 DB가 자동 저축·투자를 같이 지움

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart'; // build_runner가 생성하는 파일 (직접 수정하지 않음)

// ---- 예산 카테고리 (서버 budget_categories) ----
// @DataClassName: 한 행을 담는 생성 클래스 이름. 앱의 BudgetCategoryModel과 헷갈리지 않게 Row를 붙임
@DataClassName('CategoryRow')
class BudgetCategories extends Table {
  IntColumn get id => integer().autoIncrement()(); // PK, 1부터 자동 증가
  TextColumn get name =>
      text().withLength(min: 1, max: 10)(); // 서버 CategoryRequest와 같은 10자 제한
  IntColumn get orderIndex => integer()(); // 표시 순서
  BoolColumn get includeInDaily =>
      boolean().withDefault(const Constant(false))(); // 일일 추천 예산에 포함
  BoolColumn get showOnHome =>
      boolean().withDefault(const Constant(true))(); // 홈 예산 바에 표시
  BoolColumn get isDeleted => boolean().withDefault(
    const Constant(false),
  )(); // 소프트 삭제 (지난 거래가 이 카테고리를 가리키므로 행은 남김)
  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)(); // 홈 목록의 "그 달 말일까지 만들어진 카테고리" 판단용
}

// ---- 비율 묶음: 적용 시작 월 하나당 한 행 (서버는 이 값들이 budget_ratios 각 행에 반복됨) ----
@DataClassName('RatioSetRow')
class RatioSets extends Table {
  TextColumn get applyFrom =>
      text().withLength(min: 7, max: 7)(); // "2026-11" (문자열 비교로 월 순서 판단 가능)
  IntColumn get savingRatio => integer()(); // 저축 비율
  IntColumn get investRatio => integer()(); // 투자 비율

  @override
  Set<Column> get primaryKey => {applyFrom}; // 같은 월 묶음은 하나만 (다시 저장하면 교체)
}

// ---- 비율 항목: 묶음 안의 카테고리별 비율 ----
@DataClassName('RatioItemRow')
class RatioItems extends Table {
  // 묶음을 지우면 항목도 같이 지워짐 (같은 월로 다시 저장할 때 묶음째 교체하기 위해)
  TextColumn get applyFrom =>
      text().references(RatioSets, #applyFrom, onDelete: KeyAction.cascade)();
  IntColumn get categoryId => integer().references(BudgetCategories, #id)();
  IntColumn get ratio => integer()();

  @override
  Set<Column> get primaryKey => {applyFrom, categoryId}; // 한 묶음에 같은 카테고리 중복 불가
}

// ---- 거래 (서버 transactions) ----
@DataClassName('TransactionRow')
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title =>
      text().withLength(min: 1, max: 20)(); // 거래명 20자 (서버는 10자였지만 짧아서 늘림, 2026-12)
  IntColumn get amount => integer()(); // 원 단위 (소수 없음)
  TextColumn get type => text()(); // 수입 / 지출 / 저축 / 투자
  TextColumn get category => text()(); // 지출·수입 카테고리 이름. 저축·투자는 유형 이름. 통계는 이 문자열로 집계
  // 예산 출처: 지출·저축·투자는 필수, 수입은 null (규칙 검사는 Repository에서)
  IntColumn get budgetCategoryId =>
      integer().nullable().references(BudgetCategories, #id)();
  DateTimeColumn get date => dateTime()(); // 거래 날짜 (그날 0시로 저장)
  TextColumn get memo => text().nullable()();
  // 자동 거래면 원본 수입의 id. 원본을 지우면 DB가 이 행도 지움
  IntColumn get sourceTransactionId =>
      integer().nullable().references(Transactions, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  // (v2) 모아 둔 돈에서 꺼내 쓴 지출의 출처: '저축' 또는 '투자'. 이때 budgetCategoryId는 null
  // - 지출에서만 쓰고, 예산 카테고리 출처와 둘 중 하나만 있음 (규칙 검사는 Repository에서)
  TextColumn get fundSource => text().nullable()();
}

// ---- (v2) 수입·지출 카테고리: 거래의 "카테고리"(월급, 식비 등) 목록 ----
// - 예전에는 constants/categories.dart에 고정. 이제 사용자가 추가·이름 변경·삭제할 수 있음
// - 거래는 이 테이블의 id가 아니라 이름 문자열(transactions.category)을 저장 → 통계는 계속 문자열로 집계
//   그래서 이름을 바꾸거나 지워도 지난 거래의 카테고리 이름은 그대로 남는다.
@DataClassName('EntryCategoryRow')
class EntryCategories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get kind => text()(); // '수입' 또는 '지출'
  TextColumn get name => text().withLength(min: 1, max: 10)(); // 거래 category 칸과 같은 10자 제한
  IntColumn get orderIndex => integer()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
}

// ---- (v3) 내 자산: 예금, 적금, 파킹통장 (자산 탭) ----
// - 현재 금액은 칸으로 저장하지 않고 입출금 내역(asset_entries) 합계로 계산 (v5부터)
// - 삭제하면 입출금 내역도 같이 지워짐. 입금하며 만든 저축 거래는 가계부 기록이라 남김
@DataClassName('AssetRow')
class Assets extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 20)(); // 예: 청년미래적금
  DateTimeColumn get openedAt => dateTime()(); // 개설일 (그날 0시)
  DateTimeColumn get maturityAt => dateTime().nullable()(); // 만기일. 파킹통장처럼 만기가 없으면 null
  RealColumn get interestRate => real().nullable()(); // 연 금리(%). 3.5% → 3.5. 모르면 null
  TextColumn get memo => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().nullable()(); // 마지막으로 정보를 고친 때
  // (v4) 이자 계산용. 이미 있던 자산은 기본값(예금·단리·일반과세)으로 채워짐
  TextColumn get kind => text().withDefault(const Constant('예금'))(); // 예금 / 적금 / 파킹통장
  TextColumn get interestType =>
      text().withDefault(const Constant('단리'))(); // 단리 / 복리(월복리)
  TextColumn get taxType =>
      text().withDefault(const Constant('일반과세'))(); // 일반과세 / 비과세 / 세금우대
}

// ---- (v5) 자산 입출금 내역: 금액이 +면 입금, −면 출금 ----
// - 예산에서 가져온 입금·지출로 쓴 출금은 거래(transactions)를 같이 만들고 transaction_id로 연결
//   → 거래를 지우면 DB가 이 내역도 지움 (가계부와 자산 금액이 어긋나지 않게)
// - 예산 밖 입출금(이자, 해지, 등록 전 잔액)은 transaction_id가 null
// - (v9) 예산 채우기: − 내역 하나 + fill_category_id 또는 fill_envelope → 홈에서 그 달 그 예산에 더해짐
// - (v6) 다른 자산으로 옮기기: 보내는 쪽 −, 받는 쪽 + 내역 두 개를 만들고 transfer_peer_id로 서로 가리킴
//   → 한쪽을 지우면 저장소가 짝도 같이 지움 (서로 가리키는 외래키는 만들기 번거로워서 일반 칸으로 둠)
@DataClassName('AssetEntryRow')
class AssetEntries extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get assetId =>
      integer().references(Assets, #id, onDelete: KeyAction.cascade)(); // 자산을 지우면 내역도 삭제
  DateTimeColumn get date => dateTime()(); // 입출금 날짜 (그날 0시)
  IntColumn get amount => integer()(); // +입금 / −출금 (원)
  IntColumn get transactionId =>
      integer().nullable().references(Transactions, #id, onDelete: KeyAction.cascade)();
  TextColumn get memo => text().nullable()(); // 예산 밖 입출금의 설명 (예: 이자, 등록 전 입금)
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get transferPeerId => integer().nullable()(); // 옮기기의 짝 내역 id
  // (v7) 초기 금액: 자산을 등록할 때 이미 들어 있던 돈 (예산과 무관). 수정 폼에서 고치면 이 내역들을 다시 만듦
  BoolColumn get isInitial => boolean().withDefault(const Constant(false))();
  // (v9) 예산 채우기: 자산에서 꺼내 그 달 예산을 늘린 출금. 둘 중 하나만 값이 있음 (거래는 만들지 않음)
  IntColumn get fillCategoryId => integer().nullable()(); // 채운 예산 카테고리
  TextColumn get fillEnvelope => text().nullable()(); // 채운 봉투: '저축' 또는 '투자'
}

// 처음 만들 때 넣는 기본 수입·지출 카테고리 (예전 constants/categories.dart와 같은 목록)
const defaultIncomeCategories = ['월급', '용돈', '기타'];
const defaultExpenseCategories = ['식비', '교통', '쇼핑', '구독', '취미', '고정비', '공부', '기타'];

@DriftDatabase(
  tables: [
    BudgetCategories,
    RatioSets,
    RatioItems,
    Transactions,
    EntryCategories,
    Assets,
    AssetEntries,
  ],
)
class AppDatabase extends _$AppDatabase {
  // executor를 넘기면 그걸 사용 (테스트에서는 메모리 DB), 없으면 폰의 파일 DB 'moa'
  AppDatabase([QueryExecutor? executor]) : super(executor ?? driftDatabase(name: 'moa'));

  // 테이블 구조를 바꿀 때마다 1씩 올리고 migration에 변경 SQL을 추가 (서버의 ddl-auto=validate + schema.sql 역할)
  // 버전 기록
  // 1: 카테고리, 비율(묶음/항목), 거래
  // 2: 거래.fund_source(저축·투자에서 꺼내 쓴 지출), entry_categories(수입·지출 카테고리 관리)
  // 3: assets(내 자산: 적금, 예금, 파킹통장 등)
  // 4: assets.kind, interest_type, monthly_deposit, tax_type (이자 계산. monthly_deposit은 v8에서 삭제)
  // 5: asset_entries(입출금 내역) 추가, assets.amount 삭제 (금액 = 내역 합계)
  // 6: asset_entries.transfer_peer_id (다른 자산으로 옮기기)
  // 7: asset_entries.is_initial (초기 금액 표시 → 수정 가능)
  // 8: assets.monthly_deposit 삭제 (월 납입액 대신 "지금까지 넣은 횟수"로 초기 금액을 나눔, 횟수는 저장 안 함)
  // 9: asset_entries.fill_category_id, fill_envelope (자산에서 꺼내 예산 채우기)
  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    // 앱을 처음 설치했을 때: 모든 테이블 생성 + 기본 수입·지출 카테고리
    onCreate: (m) async {
      await m.createAll();
      await _seedEntryCategories();
    },
    // 이미 이전 버전 DB가 있는 폰: 바뀐 부분만 추가 (기존 데이터는 그대로)
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(transactions, transactions.fundSource);
        await m.createTable(entryCategories);
        await _seedEntryCategories();
      }
      if (from < 3) {
        // 자산 기능이 없던 폰: 지금 구조로 바로 만듦
        await m.createTable(assets);
        await m.createTable(assetEntries);
      } else {
        if (from < 4) {
          // v3: 이미 있는 assets 테이블에 이자 계산 칸 추가
          await m.addColumn(assets, assets.kind);
          await m.addColumn(assets, assets.interestType);
          await m.addColumn(assets, assets.taxType);
        }
        if (from < 5) {
          // v4까지 직접 적어 둔 "현재 금액"을 개설일 입금 내역 하나로 옮긴 뒤 amount 칸 삭제
          // (마이그레이션 중에는 외래키 검사가 꺼져 있음: beforeOpen에서 켬)
          await m.createTable(assetEntries);
          await customStatement(
            "INSERT INTO asset_entries (asset_id, date, amount, memo, is_initial) "
            "SELECT id, opened_at, amount, '등록 전 잔액', 1 FROM assets WHERE amount > 0",
          );
          // 정의에 없는 amount(v4까지)·monthly_deposit(v7까지) 칸을 빼고 테이블을 다시 만듦
          await m.alterTable(TableMigration(assets));
        } else {
          // v5·v6: 이미 있는 asset_entries에 칸만 추가 (v5 미만은 위에서 지금 구조로 만들어짐)
          if (from < 6) await m.addColumn(assetEntries, assetEntries.transferPeerId);
          if (from < 7) {
            await m.addColumn(assetEntries, assetEntries.isInitial);
            // 예전에 등록할 때 만든 내역은 메모로 알아볼 수 있음 → 초기 금액으로 표시
            await customStatement(
              "UPDATE asset_entries SET is_initial = 1 WHERE transaction_id IS NULL "
              "AND transfer_peer_id IS NULL AND memo IN ('등록 전 입금', '등록 전 잔액')",
            );
          }
          // v5~v7: 쓰지 않게 된 monthly_deposit 칸 삭제 (테이블을 다시 만들고 나머지 칸은 그대로 복사)
          if (from < 8) await m.alterTable(TableMigration(assets));
          if (from < 9) {
            await m.addColumn(assetEntries, assetEntries.fillCategoryId);
            await m.addColumn(assetEntries, assetEntries.fillEnvelope);
          }
        }
      }
    },
    // SQLite는 외래키 검사가 기본으로 꺼져 있음 → 연결할 때마다 켜야 references·cascade가 동작
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  Future<void> _seedEntryCategories() async {
    Future<void> seed(String kind, List<String> names) async {
      for (var i = 0; i < names.length; i++) {
        await into(entryCategories).insert(
          EntryCategoriesCompanion.insert(kind: kind, name: names[i], orderIndex: i),
        );
      }
    }

    await seed('수입', defaultIncomeCategories);
    await seed('지출', defaultExpenseCategories);
  }

  // ---- 여러 Repository가 같이 쓰는 조회 ----

  // month("2026-11") 이하에서 가장 최근 적용 월. 비율을 저장한 적이 없으면 null
  // (서버 BudgetRatioRepository.findLatestApplyFrom과 같은 쿼리: SELECT MAX(apply_from) ... WHERE apply_from <= ?)
  Future<String?> latestApplyFrom(String month) {
    final maxApplyFrom = ratioSets.applyFrom.max();
    final query = selectOnly(ratioSets)
      ..addColumns([maxApplyFrom])
      ..where(
        ratioSets.applyFrom.isSmallerOrEqualValue(month),
      ); // "YYYY-MM"은 문자열 비교 = 월 순서 비교
    return query.map((row) => row.read(maxApplyFrom)).getSingle();
  }
}

// ---- 날짜 도우미 (서버의 YearMonth 역할) ----

// DateTime → "2026-11"
String monthOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

// 예산에 반영되는 달 "2026-12": 거래 날짜의 달과 입력한 달 중 이른 달
// - 미래 날짜로 미리 넣은 거래는 입력한 달(지금) 예산에서 빠짐 (예: 12/16에 1/5 날짜로 넣으면 12월 예산)
// - 지난 날짜로 넣은 거래는 그 날짜의 달 예산 (지금까지와 같음)
// - 거래 목록·달력·지출 합계·통계는 이 값이 아니라 거래 날짜 기준
String budgetMonthOf(DateTime date, DateTime createdAt) {
  final byDate = monthOf(date);
  final byCreated = monthOf(createdAt);
  return byDate.compareTo(byCreated) <= 0 ? byDate : byCreated; // "YYYY-MM" 문자열 비교 = 월 비교
}

// 이번 달 "2026-11" (기기 시간 기준. 서버는 Asia/Seoul로 고정했지만 폰은 사용자가 있는 곳의 시간)
String currentMonth() => monthOf(DateTime.now());

// 날짜에서 시간을 버리고 그날 0시로 (거래 날짜는 "날짜"만 의미가 있음)
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
