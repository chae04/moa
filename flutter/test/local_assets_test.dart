// [역할] 내 자산(자산 탭)과 입출금의 로컬 규칙 확인
// - 자산 추가(등록 전 입금 내역)·수정·삭제, 입력 규칙, 목록 순서, D-day
// - 입금(저축 봉투 / 예산 카테고리 / 예산 밖), 출금(지출로 쓰기 / 예산 밖), 옮기기, 내역 수정, 내역·거래 연결
// - 예산 채우기, 초기 금액(추가·수정), 백업, DB 마이그레이션(v2~v8 → v9)
// - 실행: flutter test test/local_assets_test.dart

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moa/data/app_exception.dart';
import 'package:moa/data/local/app_database.dart';
import 'package:moa/data/local/backup_service.dart';
import 'package:moa/data/local/local_asset_repository.dart';
import 'package:moa/data/local/local_home_repository.dart';
import 'package:moa/data/local/local_setup.dart';
import 'package:moa/data/local/local_transaction_repository.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/models/transaction_model.dart';

Matcher throwsAppException(String message) =>
    throwsA(isA<AppException>().having((e) => e.message, 'message', message));

void main() {
  late AppDatabase db;
  late LocalAssetRepository assets;
  late LocalTransactionRepository transactions;
  late LocalHomeRepository home;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final monthStart = DateTime(now.year, now.month, 1); // 이번 달 1일 (입출금 날짜로 사용)

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    assets = LocalAssetRepository(db);
    transactions = LocalTransactionRepository(db);
    home = LocalHomeRepository(db, transactions);
    // 생활비 70%, 저축 20%, 투자 10%
    await LocalSetup(db).createInitial(
      categories: [(name: '생활비', includeInDaily: true, ratio: 70)],
      savingRatio: 20,
      investRatio: 10,
    );
  });
  tearDown(() => db.close());

  AssetModel asset({
    int id = 0,
    String name = '청년미래적금',
    String kind = AssetKind.deposit,
    DateTime? openedAt,
    DateTime? maturityAt,
    double? interestRate,
    String? memo,
  }) => AssetModel(
    id: id,
    name: name,
    kind: kind,
    openedAt: openedAt ?? DateTime(2026, 1, 15),
    maturityAt: maturityAt,
    interestRate: interestRate,
    memo: memo,
  );

  Future<AssetModel> only() async => (await assets.getAssets()).single;
  Future<int> livingId() async => (await db.select(db.budgetCategories).get()).single.id;
  Future<List<TransactionModel>> monthTx() =>
      transactions.getMonthlyTransactions(now.year, now.month);

  group('자산 추가·수정·삭제', () {
    test('공백 정리·날짜 0시로 저장, 정보 수정, 삭제', () async {
      await assets.addAsset(
        asset(
          name: '  청년미래적금 ',
          openedAt: DateTime(2026, 1, 15, 13, 30), // 시간은 버려짐
          maturityAt: DateTime(2027, 1, 15),
          interestRate: 4.5,
          memo: '   ', // 빈 메모는 null
        ),
      );
      final saved = await only();
      expect(saved.name, '청년미래적금');
      expect(saved.openedAt, DateTime(2026, 1, 15));
      expect(saved.interestRate, 4.5);
      expect(saved.memo, isNull);
      expect(saved.balance, 0); // 넣은 돈 없이 등록

      await assets.updateAsset(asset(id: saved.id, memo: '매달 50만원'));
      expect((await only()).memo, '매달 50만원');
      expect((await only()).maturityAt, isNull); // 만기를 지우면 null

      await assets.deleteAsset(saved.id);
      expect(await assets.getAssets(), isEmpty);
    });

    test('초기 금액: 예금은 개설일에 한 번, 예산·거래와 무관', () async {
      await assets.addAsset(asset(), initialAmount: 3000000);
      final a = await only();
      expect(a.balance, 3000000);
      expect(a.entries.single.date, DateTime(2026, 1, 15));
      expect(a.entries.single.sourceLabel, '초기 금액');
      expect(a.initialAmount, 3000000);
      expect(await monthTx(), isEmpty); // 거래는 만들지 않음
    });

    test('초기 금액: 적금은 넣은 횟수만큼 개설일부터 매달 똑같이 나눔, 나머지는 첫 내역에', () async {
      await assets.addAsset(
        asset(kind: AssetKind.installment, openedAt: DateTime(2026, 1, 31)),
        initialAmount: 1600000,
        initialCount: 3,
      );
      final a = await only();
      expect(a.balance, 1600000);
      expect(a.initialCount, 3);
      expect(a.entries.map((e) => '${e.date.month}/${e.date.day}:${e.amount}'), [
        '1/31:533334', // 1,600,000 ÷ 3 = 533,333 나머지 1원은 첫 내역에
        '2/28:533333', // 2월에는 31일이 없어서 말일
        '3/31:533333',
      ]);
    });

    test('초기 금액: 횟수를 비우면 개설일부터 오늘까지 매달 넣은 것으로', () async {
      final opened = DateTime(now.year, now.month - 2, 1); // 두 달 전 1일 → 오늘까지 3번
      await assets.addAsset(
        asset(kind: AssetKind.installment, openedAt: opened),
        initialAmount: 300000,
      );
      final a = await only();
      expect(a.initialCount, 3);
      expect(a.entries.every((e) => e.amount == 100000), true);
    });

    test('넣은 횟수 규칙: 1 이상, 개설일부터 오늘까지의 납입일 수 이하', () async {
      final opened = DateTime(now.year, now.month - 2, 1); // 최대 3번
      await expectLater(
        () => assets.addAsset(
          asset(kind: AssetKind.installment, openedAt: opened),
          initialAmount: 1000,
          initialCount: 4,
        ),
        throwsAppException('개설일부터 오늘까지는 최대 3번 넣을 수 있어요.'),
      );
      await expectLater(
        () => assets.addAsset(
          asset(kind: AssetKind.installment, openedAt: opened),
          initialAmount: 1000,
          initialCount: 0,
        ),
        throwsAppException('넣은 횟수는 1 이상이어야 합니다.'),
      );
      // 예금은 횟수와 상관없이 한 번
      await assets.addAsset(
        asset(openedAt: opened),
        initialAmount: 1000,
        initialCount: 9,
      );
      expect((await only()).initialCount, 1);
    });

    test('수정 폼에서 초기 금액 고치기: 초기 내역만 새로 만들고 입금은 그대로', () async {
      await assets.addAsset(
        asset(kind: AssetKind.installment, openedAt: DateTime(2026, 1, 10)),
        initialAmount: 300000,
        initialCount: 3,
      );
      final id = (await only()).id;
      await assets.deposit(
        assetId: id,
        amount: 50000,
        date: monthStart,
        source: DepositSource.outside,
      );
      final before = await only();
      expect(before.initialAmount, 300000);
      expect(before.balance, 350000);

      // 개설일과 초기 금액을 바꿈 → 초기 내역은 새 개설일부터 다시, 입금 50,000은 남음
      await assets.updateAsset(
        asset(id: id, kind: AssetKind.installment, openedAt: DateTime(2026, 2, 10)),
        initialAmount: 500000,
        initialCount: 5,
      );
      final after = await only();
      expect(after.initialAmount, 500000);
      expect(after.balance, 550000);
      expect(after.entries.where((e) => e.isInitial).first.date, DateTime(2026, 2, 10));
      expect(after.entries.where((e) => e.isInitial).length, 5);

      // initialAmount 없이 수정하면 초기 금액은 그대로
      await assets.updateAsset(
        asset(
          id: id,
          kind: AssetKind.installment,
          openedAt: DateTime(2026, 2, 10),
          memo: '메모',
        ),
      );
      expect((await only()).initialAmount, 500000);
    });

    test('초기 금액은 이미 출금한 돈보다 적게 할 수 없음', () async {
      await assets.addAsset(asset(), initialAmount: 100000);
      final id = (await only()).id;
      await assets.withdraw(assetId: id, amount: 80000, date: monthStart);
      await expectLater(
        () => assets.updateAsset(asset(id: id), initialAmount: 50000),
        throwsAppException('이미 출금한 돈이 있어서 초기 금액을 이보다 적게 할 수 없어요.'),
      );
      await assets.updateAsset(
        asset(id: id),
        initialAmount: 80000,
      ); // 현재 금액 0이 되는 데까지는 가능
      expect((await only()).balance, 0);
    });

    test('입력 규칙', () async {
      await expectLater(
        () => assets.addAsset(asset(name: ' ')),
        throwsAppException('이름을 입력해주세요.'),
      );
      await expectLater(
        () => assets.addAsset(asset(name: '가' * 21)),
        throwsAppException('이름은 20자 이내로 입력해주세요.'),
      );
      await expectLater(
        () => assets.addAsset(asset(interestRate: 101)),
        throwsAppException('금리는 0~100% 사이로 입력해주세요.'),
      );
      await expectLater(
        () => assets.addAsset(
          asset(openedAt: DateTime(2026, 3, 1), maturityAt: DateTime(2026, 2, 28)),
        ),
        throwsAppException('만기일은 개설일 이후여야 합니다.'),
      );
      await expectLater(
        () => assets.addAsset(asset(kind: '주식')),
        throwsAppException('종류를 골라주세요.'),
      );
      await expectLater(
        () => assets.updateAsset(asset(id: 999)),
        throwsAppException('자산을 찾을 수 없습니다.'),
      );
    });

    test('파킹통장은 만기·복리를 지우고 저장', () async {
      await assets.addAsset(
        AssetModel(
          name: '파킹',
          kind: AssetKind.parking,
          openedAt: DateTime(2026, 1, 1),
          maturityAt: DateTime(2027, 1, 1),
          interestType: InterestType.compound,
        ),
      );
      final p = await only();
      expect(p.maturityAt, isNull);
      expect(p.interestType, InterestType.simple);
    });

    test('목록은 만기 가까운 순, 만기 없는 자산은 뒤에', () async {
      await assets.addAsset(asset(name: '파킹통장'));
      await assets.addAsset(asset(name: '2년 적금', maturityAt: DateTime(2028, 1, 1)));
      await assets.addAsset(asset(name: '1년 예금', maturityAt: DateTime(2027, 1, 1)));
      await assets.addAsset(asset(name: 'CMA'));
      expect((await assets.getAssets()).map((a) => a.name), [
        '1년 예금',
        '2년 적금',
        '파킹통장',
        'CMA',
      ]);
    });

    test('만기까지 남은 날', () {
      final a = asset(maturityAt: DateTime(2026, 12, 31));
      expect(a.daysToMaturity(DateTime(2026, 12, 1, 23, 59)), 30); // 시간은 무시
      expect(a.daysToMaturity(DateTime(2026, 12, 31)), 0);
      expect(a.daysToMaturity(DateTime(2027, 1, 2)), -2);
      expect(asset().daysToMaturity(DateTime(2026, 12, 1)), isNull); // 만기 없음
    });
  });

  group('입금', () {
    test('저축 봉투에서: 저축 거래가 생기고 봉투에서 빠짐, 이번 달 납입 표시', () async {
      await transactions.addTransaction(
        TransactionModel(
          title: '월급',
          amount: 1000000,
          type: '수입',
          category: '월급',
          date: today,
        ),
      );
      await assets.addAsset(asset(kind: AssetKind.installment));
      final id = (await only()).id;

      await assets.deposit(
        assetId: id,
        amount: 150000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      final a = await only();
      expect(a.balance, 150000);
      expect(a.entries.single.sourceLabel, '저축 봉투에서');
      expect(a.hasDepositIn(now.year, now.month), true);

      final saving = (await monthTx()).firstWhere((t) => t.type == '저축');
      expect(saving.title, '청년미래적금');
      expect(saving.fundSource, '저축');
      expect(saving.assetName, '청년미래적금');
      expect(saving.isLocked, true); // 거래 목록에서 수정 불가

      final h = await home.getHome(now.year, now.month);
      expect(h.savingEnvelope.budget, 200000);
      expect(h.savingEnvelope.remaining, 50000);
      expect(h.totalSaving, 150000);
    });

    test('예산 카테고리에서: 그 카테고리 사용액에 들어감', () async {
      await assets.addAsset(asset());
      final living = await livingId();
      await assets.deposit(
        assetId: (await only()).id,
        amount: 30000,
        date: monthStart,
        source: DepositSource.category(living),
      );
      expect((await only()).entries.single.sourceLabel, '생활비에서');
      final h = await home.getHome(now.year, now.month);
      expect(h.categories.single.used, 30000);
      expect(h.savingEnvelope.used, 0);
    });

    test('예산 밖: 거래 없이 내역만, 메모가 표시 문구', () async {
      await assets.addAsset(asset(kind: AssetKind.parking));
      await assets.deposit(
        assetId: (await only()).id,
        amount: 6250,
        date: monthStart,
        source: DepositSource.outside,
        memo: '이자',
      );
      expect((await only()).entries.single.sourceLabel, '이자');
      expect(await monthTx(), isEmpty);
    });

    test('규칙: 금액 0 초과, 개설일 이후, 거래명은 10자로 자름', () async {
      await assets.addAsset(asset(name: '청년미래적금 2026년', openedAt: DateTime(2026, 1, 15)));
      final id = (await only()).id;
      await expectLater(
        () => assets.deposit(
          assetId: id,
          amount: 0,
          date: monthStart,
          source: DepositSource.outside,
        ),
        throwsAppException('금액은 0보다 커야 합니다.'),
      );
      await expectLater(
        () => assets.deposit(
          assetId: id,
          amount: 1000,
          date: DateTime(2026, 1, 14),
          source: DepositSource.outside,
        ),
        throwsAppException('개설일 전 날짜는 고를 수 없어요.'),
      );
      await assets.deposit(
        assetId: id,
        amount: 1000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      expect((await monthTx()).single.title, '청년미래적금 2026년'); // 자산 이름 그대로 (20자 이내)
    });
  });

  group('투자 계좌', () {
    test('입금은 투자 봉투에서 → 투자 거래, 홈 투자 합계·투자 봉투에 반영. 만기·금리는 저장 안 함', () async {
      await transactions.addTransaction(
        TransactionModel(
          title: '월급',
          amount: 1000000,
          type: '수입',
          category: '월급',
          date: today,
        ),
      );
      await assets.addAsset(
        AssetModel(
          name: '증권 계좌',
          kind: AssetKind.invest,
          openedAt: DateTime(2026, 1, 1),
          maturityAt: DateTime(2027, 1, 1), // 지워짐
          interestRate: 5, // 지워짐
        ),
      );
      final a = await only();
      expect(a.maturityAt, isNull);
      expect(a.interestRate, isNull);

      await assets.deposit(
        assetId: a.id,
        amount: 70000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      expect((await only()).entries.single.sourceLabel, '투자 봉투에서');
      final tx = (await monthTx()).firstWhere((t) => t.type != '수입');
      expect(tx.type, '투자');
      expect(tx.fundSource, '투자');

      final h = await home.getHome(now.year, now.month);
      expect(h.totalInvest, 70000);
      expect(h.totalSaving, 0);
      expect(h.investEnvelope.budget, 100000); // 1,000,000 × 10%
      expect(h.investEnvelope.remaining, 30000);
      expect(h.savingEnvelope.used, 0);
    });

    test('투자 계좌에서 꺼내 쓰면 홈 투자 합계에서 빠짐 (저축 합계는 그대로)', () async {
      await assets.addAsset(
        AssetModel(name: '증권', kind: AssetKind.invest, openedAt: DateTime(2026, 1, 1)),
        initialAmount: 500000,
      );
      await assets.withdraw(
        assetId: (await only()).id,
        amount: 100000,
        date: monthStart,
        expenseCategory: '쇼핑',
      );
      final h = await home.getHome(now.year, now.month);
      expect(h.totalInvest, -100000);
      expect(h.totalSaving, 0);
      expect((await monthTx()).single.assetKind, AssetKind.invest);
    });
  });

  group('출금', () {
    test('지출로 쓰기: 지출 거래(출처 = 자산), 이번 달 모은 돈에서 빠짐', () async {
      await assets.addAsset(
        asset(name: '파킹', kind: AssetKind.parking),
        initialAmount: 1000000,
      );
      final id = (await only()).id;
      await assets.withdraw(
        assetId: id,
        amount: 300000,
        date: monthStart,
        expenseCategory: '의료',
      );
      final a = await only();
      expect(a.balance, 700000);
      expect(a.entries.last.amount, -300000);
      expect(a.entries.last.sourceLabel, '지출 · 의료');

      final spent = (await monthTx()).single;
      expect(spent.type, '지출');
      expect(spent.category, '의료');
      expect(spent.sourceLabel, '파킹에서');

      final h = await home.getHome(now.year, now.month);
      expect(h.totalExpense, 300000);
      expect(h.totalSaving, -300000);
      expect(h.categories.single.used, 0); // 예산 카테고리에서는 안 빠짐
    });

    test('예산 밖 출금, 현재 금액보다 많이는 못 뺌', () async {
      await assets.addAsset(asset(), initialAmount: 100000);
      final id = (await only()).id;
      await expectLater(
        () => assets.withdraw(assetId: id, amount: 100001, date: monthStart),
        throwsAppException('현재 금액(100,000원)보다 많이 뺄 수 없어요.'),
      );
      await assets.withdraw(assetId: id, amount: 100000, date: monthStart, memo: '만기 해지');
      final a = await only();
      expect(a.balance, 0);
      expect(a.entries.last.sourceLabel, '만기 해지');
      expect(await monthTx(), isEmpty);
    });
  });

  group('옮기기', () {
    test('보내는 자산 −, 받는 자산 +, 거래는 없음. 내역에 상대 자산 이름', () async {
      await assets.addAsset(asset(name: '적금'), initialAmount: 1000000);
      await assets.addAsset(asset(name: '예금'));
      final list = await assets.getAssets();
      final from = list.firstWhere((a) => a.name == '적금');
      final to = list.firstWhere((a) => a.name == '예금');

      await assets.transfer(
        fromAssetId: from.id,
        toAssetId: to.id,
        amount: 600000,
        date: monthStart,
        memo: '만기',
      );
      final after = await assets.getAssets();
      final a = after.firstWhere((x) => x.name == '적금');
      final b = after.firstWhere((x) => x.name == '예금');
      expect(a.balance, 400000);
      expect(b.balance, 600000);
      expect(a.entries.last.sourceLabel, '옮김 → 예금 · 만기');
      expect(b.entries.single.sourceLabel, '옮김 ← 적금 · 만기');
      expect(b.entries.single.isTransfer, true);
      expect(await monthTx(), isEmpty); // 가계부에는 기록 안 됨
      expect((await home.getHome(now.year, now.month)).totalSaving, 0);
    });

    test('한쪽 내역을 지우면 짝도 같이 지워짐', () async {
      await assets.addAsset(asset(name: '적금'), initialAmount: 1000);
      await assets.addAsset(asset(name: '예금'));
      final list = await assets.getAssets();
      final fromId = list.firstWhere((a) => a.name == '적금').id;
      final toId = list.firstWhere((a) => a.name == '예금').id;
      await assets.transfer(
        fromAssetId: fromId,
        toAssetId: toId,
        amount: 1000,
        date: monthStart,
      );

      final received = (await assets.getAsset(toId)).entries.single;
      await assets.deleteEntry(received.id);
      expect((await assets.getAsset(toId)).balance, 0);
      expect((await assets.getAsset(fromId)).balance, 1000); // 보낸 쪽도 되돌아옴
    });

    test('받은 자산을 지우면 보낸 쪽 내역은 남고 "다른 자산"으로 표시', () async {
      await assets.addAsset(asset(name: '적금'), initialAmount: 1000);
      await assets.addAsset(asset(name: '예금'));
      final list = await assets.getAssets();
      final fromId = list.firstWhere((a) => a.name == '적금').id;
      final toId = list.firstWhere((a) => a.name == '예금').id;
      await assets.transfer(
        fromAssetId: fromId,
        toAssetId: toId,
        amount: 1000,
        date: monthStart,
      );
      await assets.deleteAsset(toId);
      final from = await assets.getAsset(fromId);
      expect(from.entries.last.sourceLabel, '옮김 → 다른 자산');
      await assets.deleteEntry(from.entries.last.id); // 짝이 없어도 지울 수 있음
      expect((await assets.getAsset(fromId)).balance, 1000);
    });

    test('규칙: 같은 자산 불가, 현재 금액 이하, 받는 자산 개설일 이후', () async {
      await assets.addAsset(asset(name: '적금'), initialAmount: 1000);
      await assets.addAsset(asset(name: '예금', openedAt: DateTime(now.year + 1, 1, 1)));
      final list = await assets.getAssets();
      final fromId = list.firstWhere((a) => a.name == '적금').id;
      final toId = list.firstWhere((a) => a.name == '예금').id;
      await expectLater(
        () => assets.transfer(
          fromAssetId: fromId,
          toAssetId: fromId,
          amount: 1,
          date: monthStart,
        ),
        throwsAppException('같은 자산으로는 옮길 수 없어요.'),
      );
      await expectLater(
        () => assets.transfer(
          fromAssetId: fromId,
          toAssetId: toId,
          amount: 1001,
          date: monthStart,
        ),
        throwsAppException('현재 금액(1,000원)보다 많이 옮길 수 없어요.'),
      );
      await expectLater(
        () => assets.transfer(
          fromAssetId: fromId,
          toAssetId: toId,
          amount: 1,
          date: monthStart,
        ),
        throwsAppException('받는 자산의 개설일 전 날짜는 고를 수 없어요.'),
      );
    });
  });

  group('예산 채우기', () {
    test('자산에서 꺼내 그 달 예산 카테고리를 채움 (거래 없음, 남은 돈 증가)', () async {
      await transactions.addTransaction(
        TransactionModel(
          title: '월급',
          amount: 1000000,
          type: '수입',
          category: '월급',
          date: today,
        ),
      );
      final living = await livingId();
      await transactions.addTransaction(
        TransactionModel(
          title: '장보기',
          amount: 730000,
          type: '지출',
          category: '식비',
          budgetCategoryId: living,
          date: today,
        ),
      ); // 생활비 700,000 예산에서 30,000 초과
      await assets.addAsset(
        asset(name: '파킹', kind: AssetKind.parking),
        initialAmount: 100000,
      );
      final id = (await only()).id;

      await assets.fillBudget(
        assetId: id,
        amount: 50000,
        date: monthStart,
        categoryId: living,
        memo: '생활비 부족',
      );
      final a = await only();
      expect(a.balance, 50000);
      expect(a.entries.last.sourceLabel, '예산 채우기 → 생활비 · 생활비 부족');
      expect(a.entries.last.isFill, true);

      final h = await home.getHome(now.year, now.month);
      final c = h.categories.single;
      expect(c.filled, 50000);
      expect(c.remaining, 20000); // 700,000 + 50,000 − 730,000
      expect(h.totalExpense, 730000); // 지출 합계는 그대로
      expect(h.totalSaving, 0); // 저축 합계에도 영향 없음
      expect((await monthTx()).length, 2); // 거래는 늘지 않음
    });

    test('지난달에 채운 돈은 이번 달로 넘어옴 (저축 봉투)', () async {
      final lastMonth = DateTime(now.year, now.month - 1, 1);
      await assets.addAsset(
        asset(
          name: '파킹',
          kind: AssetKind.parking,
          openedAt: DateTime(now.year - 1, 1, 1),
        ),
        initialAmount: 100000,
      );
      await assets.fillBudget(
        assetId: (await only()).id,
        amount: 30000,
        date: lastMonth,
        envelope: '저축',
      );
      final h = await home.getHome(now.year, now.month);
      expect(h.savingEnvelope.filled, 0); // 이번 달에 채운 건 없음
      expect(h.savingEnvelope.carryover, 30000); // 지난달에 채운 돈이 넘어옴
      expect(h.savingEnvelope.remaining, 30000);
    });

    test('미래 날짜로 채우면 지금 달 예산에 반영', () async {
      await assets.addAsset(asset(), initialAmount: 10000);
      await assets.fillBudget(
        assetId: (await only()).id,
        amount: 3000,
        date: DateTime(now.year, now.month + 1, 3),
        envelope: '저축',
      );
      expect((await home.getHome(now.year, now.month)).savingEnvelope.filled, 3000);
      final next = DateTime(now.year, now.month + 1);
      expect((await home.getHome(next.year, next.month)).savingEnvelope.filled, 0);
    });

    test('규칙: 채울 곳 하나만, 현재 금액 이하', () async {
      await assets.addAsset(asset(), initialAmount: 1000);
      final id = (await only()).id;
      await expectLater(
        () => assets.fillBudget(assetId: id, amount: 100, date: monthStart),
        throwsAppException('채울 예산을 하나 골라주세요.'),
      );
      await expectLater(
        () => assets.fillBudget(
          assetId: id,
          amount: 1001,
          date: monthStart,
          envelope: '투자',
        ),
        throwsAppException('현재 금액(1,000원)보다 많이 채울 수 없어요.'),
      );
      await expectLater(
        () =>
            assets.fillBudget(assetId: id, amount: 10, date: monthStart, envelope: '비상금'),
        throwsAppException('채울 봉투는 저축 또는 투자여야 합니다.'),
      );
    });

    test('수정·삭제: 다른 예산으로 바꾸거나 지우면 홈에 바로 반영', () async {
      await assets.addAsset(asset(), initialAmount: 100000);
      final id = (await only()).id;
      final living = await livingId();
      await assets.fillBudget(
        assetId: id,
        amount: 20000,
        date: monthStart,
        categoryId: living,
      );
      final entry = (await only()).entries.last;
      expect(entry.fillCategoryId, living);

      await assets.updateEntry(
        entry.id,
        AssetEntryInput.fill(
          assetId: id,
          amount: 25000,
          date: monthStart,
          fillEnvelope: '투자',
        ),
      );
      var h = await home.getHome(now.year, now.month);
      expect(h.categories.single.filled, 0);
      expect(h.investEnvelope.filled, 25000);

      await assets.deleteEntry((await only()).entries.last.id);
      h = await home.getHome(now.year, now.month);
      expect(h.investEnvelope.filled, 0);
      expect((await only()).balance, 100000);
    });
  });

  group('예산 봉투 내역', () {
    test('카테고리 봉투: 그 달 그 카테고리에서 나간 거래(미리 넣은 것 포함) + 채운 돈', () async {
      final living = await livingId();
      TransactionModel spend(int amount, DateTime date) => TransactionModel(
        title: '지출',
        amount: amount,
        type: '지출',
        category: '식비',
        budgetCategoryId: living,
        date: date,
      );
      await transactions.addTransaction(spend(1000, today));
      await transactions.addTransaction(
        spend(2000, DateTime(now.year, now.month + 1, 3)),
      ); // 미리 입력
      await transactions.addTransaction(
        TransactionModel(
          title: '다른',
          amount: 5,
          type: '지출',
          category: '식비',
          fundSource: '저축',
          date: today,
        ),
      ); // 다른 봉투
      await assets.addAsset(asset(), initialAmount: 10000);
      await assets.fillBudget(
        assetId: (await only()).id,
        amount: 3000,
        date: monthStart,
        categoryId: living,
      );

      final d = await home.getEnvelopeDetail(now.year, now.month, categoryId: living);
      expect(d.transactions.map((t) => t.amount).toSet(), {1000, 2000});
      expect(d.fills.single.amount, 3000);
      expect(d.fills.single.assetName, '청년미래적금');
    });

    test('저축 봉투: 봉투에서 넣은 저축 거래', () async {
      await assets.addAsset(asset());
      await assets.deposit(
        assetId: (await only()).id,
        amount: 7000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      final d = await home.getEnvelopeDetail(now.year, now.month, envelope: '저축');
      expect(d.transactions.single.amount, 7000);
      expect(d.transactions.single.assetName, '청년미래적금');
      expect(
        (await home.getEnvelopeDetail(now.year, now.month, envelope: '투자')).transactions,
        isEmpty,
      );
    });
  });

  group('내역 수정', () {
    test('입금: 금액·날짜·메모·가져온 곳을 바꾸면 연결된 저축 거래도 따라 바뀜', () async {
      await assets.addAsset(asset());
      final id = (await only()).id;
      await assets.deposit(
        assetId: id,
        amount: 10000,
        date: monthStart,
        source: DepositSource.envelope,
        memo: '첫 입금',
      );
      final entry = (await only()).entries.single;
      expect(entry.memo, '첫 입금'); // 거래의 메모가 폼에 채워짐

      final living = await livingId();
      await assets.updateEntry(
        entry.id,
        AssetEntryInput.deposit(
          assetId: id,
          amount: 25000,
          date: today,
          source: DepositSource.category(living),
          memo: '고침',
        ),
      );
      final edited = (await only()).entries.single;
      expect(edited.amount, 25000);
      expect(edited.date, today);
      expect(edited.budgetCategoryId, living);
      expect(edited.sourceLabel, '생활비에서');

      final tx = (await monthTx()).single; // 거래도 하나만 (예전 것은 지워짐)
      expect(tx.amount, 25000);
      expect(tx.budgetCategoryName, '생활비');
      expect(tx.memo, '고침');
    });

    test('예산 밖 입금 ↔ 저축 봉투: 거래가 생기거나 없어짐', () async {
      await assets.addAsset(asset());
      final id = (await only()).id;
      await assets.deposit(
        assetId: id,
        amount: 5000,
        date: monthStart,
        source: DepositSource.outside,
        memo: '이자',
      );
      await assets.updateEntry(
        (await only()).entries.single.id,
        AssetEntryInput.deposit(
          assetId: id,
          amount: 5000,
          date: monthStart,
          source: DepositSource.envelope,
        ),
      );
      expect((await monthTx()).single.type, '저축');

      await assets.updateEntry(
        (await only()).entries.single.id,
        AssetEntryInput.deposit(
          assetId: id,
          amount: 5000,
          date: monthStart,
          source: DepositSource.outside,
          memo: '이자',
        ),
      );
      expect(await monthTx(), isEmpty);
      expect((await only()).entries.single.sourceLabel, '이자');
    });

    test('출금: 지출로 쓰기 → 옮기기로 바꾸면 지출 거래는 없어지고 상대 자산에 들어감', () async {
      await assets.addAsset(asset(name: '파킹'), initialAmount: 100000);
      await assets.addAsset(asset(name: '예금'));
      final list = await assets.getAssets();
      final fromId = list.firstWhere((a) => a.name == '파킹').id;
      final toId = list.firstWhere((a) => a.name == '예금').id;
      await assets.withdraw(
        assetId: fromId,
        amount: 30000,
        date: monthStart,
        expenseCategory: '의료',
      );
      final spent = (await assets.getAsset(fromId)).entries.last;
      expect(spent.expenseCategory, '의료');

      await assets.updateEntry(
        spent.id,
        AssetEntryInput.transfer(
          assetId: fromId,
          toAssetId: toId,
          amount: 30000,
          date: monthStart,
        ),
      );
      expect(await monthTx(), isEmpty);
      expect((await assets.getAsset(fromId)).balance, 70000);
      final received = (await assets.getAsset(toId)).entries.single;
      expect(received.amount, 30000);
      expect(received.peerAssetId, fromId); // 받은 쪽에서 보낸 자산을 알 수 있음
    });

    test('옮기기 금액·받는 자산 바꾸기', () async {
      await assets.addAsset(asset(name: 'A'), initialAmount: 100000);
      await assets.addAsset(asset(name: 'B'));
      await assets.addAsset(asset(name: 'C'));
      final list = await assets.getAssets();
      int idOf(String n) => list.firstWhere((a) => a.name == n).id;
      await assets.transfer(
        fromAssetId: idOf('A'),
        toAssetId: idOf('B'),
        amount: 10000,
        date: monthStart,
      );
      final out = (await assets.getAsset(idOf('A'))).entries.last;
      await assets.updateEntry(
        out.id,
        AssetEntryInput.transfer(
          assetId: idOf('A'),
          toAssetId: idOf('C'),
          amount: 40000,
          date: monthStart,
        ),
      );
      expect((await assets.getAsset(idOf('A'))).balance, 60000);
      expect((await assets.getAsset(idOf('B'))).balance, 0);
      expect((await assets.getAsset(idOf('C'))).balance, 40000);
    });

    test('출금 금액은 (현재 금액 + 원래 출금액)까지. 규칙에 어긋나면 원래 내역이 그대로 남음', () async {
      await assets.addAsset(asset(), initialAmount: 1000);
      final id = (await only()).id;
      await assets.withdraw(
        assetId: id,
        amount: 400,
        date: monthStart,
        expenseCategory: '식비',
      );
      final out = (await only()).entries.last;

      await expectLater(
        () => assets.updateEntry(
          out.id,
          AssetEntryInput.withdraw(
            assetId: id,
            amount: 1001,
            date: monthStart,
            expenseCategory: '식비',
          ),
        ),
        throwsAppException('현재 금액(1,000원)보다 많이 뺄 수 없어요.'),
      );
      // 되돌아감: 원래 400원 출금과 지출 거래가 그대로
      final a = await only();
      expect(a.balance, 600);
      expect(a.entries.last.amount, -400);
      expect((await monthTx()).single.amount, 400);

      // 1,000원(현재 600 + 원래 400)까지는 가능
      await assets.updateEntry(
        out.id,
        AssetEntryInput.withdraw(
          assetId: id,
          amount: 1000,
          date: monthStart,
          expenseCategory: '식비',
        ),
      );
      expect((await only()).balance, 0);
    });
  });

  group('내역과 거래 연결', () {
    test('내역을 지우면 거래도, 거래를 지우면 내역도 지워짐. 거래 목록에서 수정은 막힘', () async {
      await assets.addAsset(asset());
      final id = (await only()).id;
      for (var i = 0; i < 2; i++) {
        await assets.deposit(
          assetId: id,
          amount: 10000,
          date: monthStart,
          source: DepositSource.envelope,
        );
      }
      expect((await monthTx()).length, 2);

      // 상세에서 내역 삭제 → 거래도 삭제
      await assets.deleteEntry((await only()).entries.first.id);
      expect((await monthTx()).length, 1);

      // 거래 목록에서 수정 시도 → 막힘
      final linked = (await monthTx()).single;
      await expectLater(
        () => transactions.updateTransaction(linked),
        throwsAppException('자산 입출금 거래는 자산 탭의 입출금 내역에서 수정해주세요.'),
      );

      // 거래 목록에서 삭제 → 내역도 삭제
      await transactions.deleteTransaction(linked.id);
      expect((await only()).entries, isEmpty);
    });

    test('자산을 지우면 내역은 지워지고, 입금하며 만든 저축 거래는 남음', () async {
      await assets.addAsset(asset());
      final id = (await only()).id;
      await assets.deposit(
        assetId: id,
        amount: 10000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      await assets.deleteAsset(id);
      expect(await db.select(db.assetEntries).get(), isEmpty);
      final left = (await monthTx()).single;
      expect(left.type, '저축');
      expect(left.isLocked, false); // 연결이 끊겨서 이제 거래 목록에서 수정 가능
    });
  });

  group('백업', () {
    test('v5: 자산·입출금 내역·거래 연결까지 되살림', () async {
      await assets.addAsset(
        asset(maturityAt: DateTime(2027, 1, 15), interestRate: 3.25),
        initialAmount: 500000,
      );
      await assets.deposit(
        assetId: (await only()).id,
        amount: 10000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      final json = await BackupService(db).exportJson();

      final other = AppDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      await BackupService(other).importJson(json);
      final restored = (await LocalAssetRepository(other).getAssets()).single;
      expect(restored.interestRate, 3.25);
      expect(restored.balance, 510000);
      expect(restored.entries.last.sourceLabel, '저축 봉투에서');
      final tx = (await LocalTransactionRepository(
        other,
      ).getMonthlyTransactions(now.year, now.month)).single;
      expect(tx.assetName, '청년미래적금');
    });

    test('v3·v4 백업: 자산의 amount를 개설일 입금 하나로, 없는 칸은 기본값', () async {
      final opened = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      await BackupService(db).importJson('''
{"app": "moa", "version": 3, "categories": [], "ratioSets": [], "ratioItems": [], "transactions": [],
 "assets": [{"id": 1, "name": "옛 적금", "openedAt": $opened, "maturityAt": null,
   "interestRate": 3.0, "amount": 500000, "memo": null, "createdAt": $opened, "updatedAt": null}]}
''');
      final a = await only();
      expect(a.name, '옛 적금');
      expect(a.kind, AssetKind.deposit);
      expect(a.taxType, TaxType.normal);
      expect(a.balance, 500000);
      expect(a.entries.single.date, DateTime(2026, 1, 1));
    });

    test('v6 백업: isInitial이 없으면 예전 "등록 전" 메모로 초기 금액을 알아봄', () async {
      final d = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      await BackupService(db).importJson('''
{"app": "moa", "version": 6, "categories": [], "ratioSets": [], "ratioItems": [], "transactions": [],
 "assets": [{"id": 1, "name": "적금", "kind": "적금", "openedAt": $d, "maturityAt": null,
   "interestRate": null, "interestType": "단리", "monthlyDeposit": null, "taxType": "일반과세",
   "memo": null, "createdAt": $d, "updatedAt": null}],
 "assetEntries": [
   {"id": 1, "assetId": 1, "date": $d, "amount": 300000, "transactionId": null, "memo": "등록 전 입금", "createdAt": $d, "transferPeerId": null},
   {"id": 2, "assetId": 1, "date": $d, "amount": 1000, "transactionId": null, "memo": "이자", "createdAt": $d, "transferPeerId": null}
 ]}
''');
      final a = await only();
      expect(a.initialAmount, 300000);
      expect(a.balance, 301000);
    });

    test('v2 백업(자산 없음): 지금 자산과 금액은 그대로, 거래 연결만 끊김', () async {
      await assets.addAsset(asset());
      await assets.deposit(
        assetId: (await only()).id,
        amount: 10000,
        date: monthStart,
        source: DepositSource.envelope,
      );
      await BackupService(db).importJson(
        '{"app": "moa", "version": 2, "categories": [], "ratioSets": [], "ratioItems": [], "transactions": []}',
      );
      final a = await only();
      expect(a.balance, 10000);
      expect(a.entries.single.transactionId, isNull);
    });
  });

  group('마이그레이션', () {
    Future<File> tempDb(String name) async {
      final dir = await Directory.systemTemp.createTemp(name);
      addTearDown(() => dir.delete(recursive: true));
      return File('${dir.path}/moa.sqlite');
    }

    // v4까지의 assets 테이블 (amount 칸 있음). withV4Columns가 false면 v3 모양
    String oldAssetsTable({required bool withV4Columns}) =>
        'CREATE TABLE assets (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, '
        'opened_at INTEGER NOT NULL, maturity_at INTEGER NULL, interest_rate REAL NULL, '
        'amount INTEGER NOT NULL, memo TEXT NULL, '
        "created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)), "
        'updated_at INTEGER NULL'
        '${withV4Columns ? ", kind TEXT NOT NULL DEFAULT '적금', interest_type TEXT NOT NULL DEFAULT '복리', "
                  "monthly_deposit INTEGER NULL, tax_type TEXT NOT NULL DEFAULT '비과세'" : ''})';

    Future<void> makeOldDb(File file, int version) async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE asset_entries');
      await old.customStatement('DROP TABLE assets');
      await old.customStatement(oldAssetsTable(withV4Columns: version >= 4));
      await old.customStatement(
        "INSERT INTO assets (name, opened_at, amount) VALUES ('옛 자산', "
        '${DateTime(2026, 1, 1).millisecondsSinceEpoch ~/ 1000}, 1000000)',
      );
      await old.customStatement('PRAGMA user_version = $version');
      await old.close();
    }

    test('v8 → v9: 입출금 내역에 예산 채우기 칸이 추가되고 기존 내역은 그대로', () async {
      final file = await tempDb('moa_v8');
      final v8 = AppDatabase(NativeDatabase(file));
      await LocalAssetRepository(v8).addAsset(asset(), initialAmount: 7000);
      await v8.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_category_id');
      await v8.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_envelope');
      await v8.customStatement('PRAGMA user_version = 8');
      await v8.close();

      final db9 = AppDatabase(NativeDatabase(file));
      addTearDown(db9.close);
      final repo = LocalAssetRepository(db9);
      final a = (await repo.getAssets()).single;
      expect(a.balance, 7000);
      await repo.fillBudget(
        assetId: a.id,
        amount: 1000,
        date: monthStart,
        envelope: '저축',
      );
      expect((await repo.getAssets()).single.balance, 6000);
    });

    test('v7 → v8: 자산의 monthly_deposit 칸이 지워지고 자산·내역은 그대로', () async {
      final file = await tempDb('moa_v7');
      final v7 = AppDatabase(NativeDatabase(file));
      await LocalAssetRepository(v7).addAsset(
        asset(kind: AssetKind.installment, interestRate: 3),
        initialAmount: 5000,
        initialCount: 1,
      );
      await v7.customStatement(
        'ALTER TABLE assets ADD COLUMN monthly_deposit INTEGER NULL',
      );
      await v7.customStatement('UPDATE assets SET monthly_deposit = 5000');
      await v7.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_category_id');
      await v7.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_envelope');
      await v7.customStatement('PRAGMA user_version = 7');
      await v7.close();

      final db8 = AppDatabase(NativeDatabase(file));
      addTearDown(db8.close);
      final a = (await LocalAssetRepository(db8).getAssets()).single;
      expect(a.kind, AssetKind.installment);
      expect(a.interestRate, 3);
      expect(a.balance, 5000); // 내역이 지워지지 않음 (테이블을 다시 만들어도)
      final columns = await db8.customSelect('PRAGMA table_info(assets)').get();
      expect(columns.any((c) => c.read<String>('name') == 'monthly_deposit'), false);
    });

    test('v6 → v7: 예전 "등록 전" 내역이 초기 금액으로 표시됨', () async {
      final file = await tempDb('moa_v6');
      final v6 = AppDatabase(NativeDatabase(file));
      final repo6 = LocalAssetRepository(v6);
      await repo6.addAsset(asset(), initialAmount: 5000);
      final id = (await repo6.getAssets()).single.id;
      await repo6.deposit(
        assetId: id,
        amount: 100,
        date: monthStart,
        source: DepositSource.outside,
        memo: '이자',
      );
      // v6 모양으로: 메모를 예전 문구로 바꾸고 is_initial 칸 삭제
      await v6.customStatement(
        "UPDATE asset_entries SET memo = '등록 전 입금' WHERE is_initial = 1",
      );
      await v6.customStatement('ALTER TABLE asset_entries DROP COLUMN is_initial');
      await v6.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_category_id');
      await v6.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_envelope');
      await v6.customStatement('PRAGMA user_version = 6');
      await v6.close();

      final db7 = AppDatabase(NativeDatabase(file));
      addTearDown(db7.close);
      final a = (await LocalAssetRepository(db7).getAssets()).single;
      expect(a.initialAmount, 5000); // 예전 등록 전 내역만
      expect(a.balance, 5100);
    });

    test('v5 → v6: 입출금 내역에 옮기기 칸이 추가되고 기존 내역은 그대로', () async {
      final file = await tempDb('moa_v5');
      final v5 = AppDatabase(NativeDatabase(file));
      await LocalAssetRepository(v5).addAsset(asset(), initialAmount: 5000);
      await v5.customStatement('ALTER TABLE asset_entries DROP COLUMN transfer_peer_id');
      await v5.customStatement('ALTER TABLE asset_entries DROP COLUMN is_initial');
      await v5.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_category_id');
      await v5.customStatement('ALTER TABLE asset_entries DROP COLUMN fill_envelope');
      await v5.customStatement('PRAGMA user_version = 5');
      await v5.close();

      final db6 = AppDatabase(NativeDatabase(file));
      addTearDown(db6.close);
      final repo = LocalAssetRepository(db6);
      expect((await repo.getAssets()).single.balance, 5000);
      await repo.addAsset(asset(name: '예금'));
      final list = await repo.getAssets();
      await repo.transfer(
        fromAssetId: list.firstWhere((a) => a.name != '예금').id,
        toAssetId: list.firstWhere((a) => a.name == '예금').id,
        amount: 1000,
        date: monthStart,
      );
      expect((await repo.getAssets()).firstWhere((a) => a.name == '예금').balance, 1000);
    });

    test('v4 → v5: 적어 둔 금액이 개설일 입금 내역으로 옮겨지고 다른 칸은 그대로', () async {
      final file = await tempDb('moa_v4');
      await makeOldDb(file, 4);
      final db5 = AppDatabase(NativeDatabase(file));
      addTearDown(db5.close);
      final a = (await LocalAssetRepository(db5).getAssets()).single;
      expect(a.name, '옛 자산');
      expect(a.kind, AssetKind.installment); // v4 칸 값 유지
      expect(a.taxType, TaxType.free);
      expect(a.balance, 1000000);
      expect(a.entries.single.sourceLabel, '등록 전 잔액');
    });

    test('v3 → v5: v4 칸은 기본값으로 추가되고 금액도 옮겨짐', () async {
      final file = await tempDb('moa_v3');
      await makeOldDb(file, 3);
      final db5 = AppDatabase(NativeDatabase(file));
      addTearDown(db5.close);
      final a = (await LocalAssetRepository(db5).getAssets()).single;
      expect(a.kind, AssetKind.deposit);
      expect(a.interestType, InterestType.simple);
      expect(a.balance, 1000000);
    });

    test('v2 → v5: 자산 테이블이 새로 생기고 기존 데이터는 그대로', () async {
      final file = await tempDb('moa_v2');
      final v2 = AppDatabase(NativeDatabase(file));
      await v2
          .into(v2.budgetCategories)
          .insert(BudgetCategoriesCompanion.insert(name: '생활비', orderIndex: 0));
      await v2.customStatement('DROP TABLE asset_entries');
      await v2.customStatement('DROP TABLE assets');
      await v2.customStatement('PRAGMA user_version = 2');
      await v2.close();

      final db5 = AppDatabase(NativeDatabase(file));
      addTearDown(db5.close);
      expect((await db5.select(db5.budgetCategories).get()).single.name, '생활비');
      await LocalAssetRepository(db5).addAsset(asset(), initialAmount: 1000);
      expect((await LocalAssetRepository(db5).getAssets()).single.balance, 1000);
    });
  });
}
