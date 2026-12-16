// [역할] 앱 개선 기능의 로컬 규칙 확인
// - 저축·투자에서 꺼내 쓴 지출(fundSource), 수입·지출 카테고리 관리, 통계, DB v1 → v2 마이그레이션
// - 실행: flutter test test/local_features_test.dart

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moa/data/app_exception.dart';
import 'package:moa/data/local/app_database.dart';
import 'package:moa/data/local/backup_service.dart';
import 'package:moa/data/local/local_entry_category_repository.dart';
import 'package:moa/data/local/local_home_repository.dart';
import 'package:moa/data/local/local_setup.dart';
import 'package:moa/data/local/local_stats_repository.dart';
import 'package:moa/data/local/local_transaction_repository.dart';
import 'package:moa/models/transaction_model.dart';

// 비동기 함수의 에러는 await expectLater(...)로 검사해야 다음 줄이 검사가 끝난 뒤에 실행됨
Matcher throwsAppException(String message) =>
    throwsA(isA<AppException>().having((e) => e.message, 'message', message));

void main() {
  late AppDatabase db;
  late LocalTransactionRepository transactions;
  late LocalHomeRepository home;
  late LocalEntryCategoryRepository entries;
  late LocalStatsRepository stats;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    transactions = LocalTransactionRepository(db);
    home = LocalHomeRepository(db, transactions);
    entries = LocalEntryCategoryRepository(db);
    stats = LocalStatsRepository(db);
    await LocalSetup(db).createInitial(
      categories: [(name: '생활비', includeInDaily: true, ratio: 70)],
      savingRatio: 20,
      investRatio: 10,
    );
  });
  tearDown(() => db.close());

  TransactionModel tx({
    required String type,
    required int amount,
    String category = '식비',
    int? budgetCategoryId,
    String? fundSource,
    DateTime? date,
  }) => TransactionModel(
    title: '거래',
    amount: amount,
    type: type,
    category: category,
    budgetCategoryId: budgetCategoryId,
    fundSource: fundSource,
    date: date ?? today,
  );

  group('봉투에서 꺼내 쓴 지출', () {
    test('카테고리 사용액에서는 빠지고 그 봉투에서 빠짐, 지출 합계·통계에는 포함', () async {
      await transactions.addTransaction(tx(type: '수입', amount: 1000000, category: '월급'));
      await transactions.addTransaction(
        tx(type: '지출', amount: 50000, category: '의료', fundSource: '저축'),
      );

      final h = await home.getHome(now.year, now.month);
      expect(h.totalExpense, 50000); // 지출 합계에는 포함
      expect(h.savingEnvelope.budget, 200000); // 1,000,000 × 20%
      expect(h.savingEnvelope.remaining, 150000); // 저축 봉투에서 50,000 꺼냄
      expect(h.investEnvelope.remaining, 100000); // 투자 봉투는 그대로
      expect(h.totalSaving, 0); // 실제로 저축한 돈은 없음
      expect(h.categories.single.used, 0); // 생활비 사용액에는 안 들어감

      final list = await transactions.getMonthlyTransactions(now.year, now.month);
      final spent = list.firstWhere((t) => t.fundSource != null);
      expect(spent.budgetCategoryId, isNull);
      expect(spent.sourceLabel, '저축 봉투에서');

      final c = await stats.getCategoryStats(now.year, now.month);
      expect(c.categories.single.category, '의료');
    });

    test('봉투 예산보다 많이 꺼내면 남은 돈이 음수', () async {
      await transactions.addTransaction(
        tx(type: '지출', amount: 30000, category: '의료', fundSource: '투자'),
      );
      final h = await home.getHome(now.year, now.month);
      expect(h.investEnvelope.remaining, -30000); // 수입이 없어서 예산 0 - 꺼낸 30,000
    });

    test('출처는 저축 또는 투자 봉투만, 저축 거래는 저축 봉투만', () async {
      await expectLater(
        () => transactions.addTransaction(tx(type: '저축', amount: 1000, fundSource: '투자')),
        throwsAppException('저축은 저축 봉투나 예산 카테고리에서만 가져올 수 있어요.'),
      );
      await expectLater(
        () =>
            transactions.addTransaction(tx(type: '지출', amount: 1000, fundSource: '비상금')),
        throwsAppException('출처는 저축 또는 투자여야 합니다.'),
      );
    });
  });

  group('오늘 남은 돈', () {
    // 생활비 70%(일일 예산 포함), 수입 1,000,000원 → 생활비 예산 700,000원
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final remainingDays = daysInMonth - now.day + 1; // 오늘 포함
    final todayBudget = (700000 / remainingDays).round(); // 오늘 추천
    int? future(int usedToday) =>
        remainingDays > 1 ? ((700000 - usedToday) / (remainingDays - 1)).round() : null;

    test('오늘 추천 안에서 쓰면: 오늘 추천·하루 추천 금액 그대로, 오늘 남은 돈만 줄어듦', () async {
      final living = (await db.select(db.budgetCategories).get()).single.id;
      await transactions.addTransaction(tx(type: '수입', amount: 1000000, category: '월급'));

      final before = await home.getHome(now.year, now.month);
      expect(before.todayBudget, todayBudget);
      expect(before.todayRemaining, todayBudget);
      expect(before.dailyBudget, future(todayBudget));

      await transactions.addTransaction(
        tx(type: '지출', amount: 1000, budgetCategoryId: living),
      );
      await transactions.addTransaction(
        tx(type: '지출', amount: 5000, fundSource: '저축'),
      ); // 일일 예산 밖

      final after = await home.getHome(now.year, now.month);
      expect(after.todayBudget, todayBudget); // 그날은 그대로
      expect(after.todaySpent, 1000); // 저축에서 꺼낸 돈은 제외
      expect(after.todayRemaining, todayBudget - 1000);
      expect(after.dailyBudget, future(todayBudget)); // 추천 안에서 썼으면 내일부터 금액도 그대로
    });

    test('오늘 넘게 써서 마이너스면: 넘은 만큼 남은 날의 하루 추천 금액이 줄어듦', () async {
      final living = (await db.select(db.budgetCategories).get()).single.id;
      await transactions.addTransaction(tx(type: '수입', amount: 1000000, category: '월급'));
      final spent = todayBudget + 50000; // 50,000원 초과
      await transactions.addTransaction(
        tx(type: '지출', amount: spent, budgetCategoryId: living),
      );

      final h = await home.getHome(now.year, now.month);
      expect(h.todayBudget, todayBudget);
      expect(h.todayRemaining, -50000);
      expect(h.dailyBudget, future(spent)); // 실제로 쓴 만큼 빼고 나눔
      if (remainingDays > 1) expect(h.dailyBudget! < future(todayBudget)!, true);
    });

    test('다음 달은 하루 추천 금액만 있고 오늘 값은 없음', () async {
      final next = DateTime(now.year, now.month + 1);
      final h = await home.getHome(next.year, next.month);
      expect(h.dailyBudget, isNotNull);
      expect(h.todayBudget, isNull);
      expect(h.todaySpent, isNull);
      expect(h.todayRemaining, isNull);
    });
  });

  group('지난달 남은 돈 넘기기 (이월)', () {
    // 생활비 70%(일일), 저축 20%, 투자 10% 비율을 두 달 전부터 적용 (첫 실행 설정은 이번 달부터라 앞으로 당김)
    final lastMonth = DateTime(now.year, now.month - 1, 1);
    final twoMonthsAgo = DateTime(now.year, now.month - 2, 1);
    late int living;

    setUp(() async {
      living = (await db.select(db.budgetCategories).get()).single.id;
      final from = monthOf(twoMonthsAgo);
      await db
          .into(db.ratioSets)
          .insert(
            RatioSetsCompanion.insert(applyFrom: from, savingRatio: 20, investRatio: 10),
          );
      await db
          .into(db.ratioItems)
          .insert(
            RatioItemsCompanion.insert(applyFrom: from, categoryId: living, ratio: 70),
          );
    });

    Future<void> income(DateTime date, int amount) => transactions.addTransaction(
      tx(type: '수입', amount: amount, category: '월급', date: date),
    );
    Future<void> spend(DateTime date, int amount) => transactions.addTransaction(
      tx(type: '지출', amount: amount, budgetCategoryId: living, date: date),
    );

    test('지난달 남은 돈이 이번 달 예산에 더해짐 (카테고리·저축 봉투)', () async {
      await income(lastMonth, 1000000); // 생활비 700,000 / 저축 200,000 / 투자 100,000
      await spend(lastMonth, 600000); // 생활비 100,000 남음
      await transactions.addTransaction(
        tx(type: '저축', amount: 150000, category: '저축', fundSource: '저축', date: lastMonth),
      ); // 저축 봉투 50,000 남음
      await income(today, 1000000);

      final h = await home.getHome(now.year, now.month);
      final c = h.categories.single;
      expect(c.budget, 700000); // 이번 달 예산은 그대로
      expect(c.carryover, 100000);
      expect(c.remaining, 800000);
      expect(h.savingEnvelope.carryover, 50000);
      expect(h.savingEnvelope.remaining, 250000);
      expect(h.investEnvelope.carryover, 100000); // 지난달 투자 봉투는 하나도 안 씀
    });

    test('지난달 초과한 만큼 이번 달 예산에서 빠짐', () async {
      await income(lastMonth, 1000000);
      await spend(lastMonth, 730000); // 30,000 초과
      await income(today, 1000000);
      final c = (await home.getHome(now.year, now.month)).categories.single;
      expect(c.carryover, -30000);
      expect(c.remaining, 670000);
    });

    test('계속 누적: 두 달 전 남은 돈도 지난달을 거쳐 이번 달까지', () async {
      await income(twoMonthsAgo, 1000000);
      await spend(twoMonthsAgo, 690000); // 10,000 남음
      await income(lastMonth, 1000000);
      await spend(lastMonth, 680000); // 20,000 남음
      final c = (await home.getHome(now.year, now.month)).categories.single;
      expect(c.carryover, 30000);
      // 지난달 화면에서는 두 달 전 것만 넘어옴
      final last = (await home.getHome(
        lastMonth.year,
        lastMonth.month,
      )).categories.single;
      expect(last.carryover, 10000);
      expect(last.remaining, 30000);
    });

    test('하루 추천 금액도 넘어온 돈을 포함해서 계산', () async {
      await income(today, 1000000);
      final before = (await home.getHome(now.year, now.month)).todayBudget!;
      await income(lastMonth, 1000000); // 지난달 생활비 700,000을 하나도 안 씀 → 이번 달로
      final after = (await home.getHome(now.year, now.month)).todayBudget!;
      expect(after > before, true);
    });
  });

  group('미래 날짜 거래는 입력한 달 예산에 반영', () {
    final nextMonth = DateTime(now.year, now.month + 1, 5);
    late int living;
    setUp(() async => living = (await db.select(db.budgetCategories).get()).single.id);

    test('다음 달 날짜로 지금 넣은 지출: 이번 달 예산에서 빠지고, 목록·지출 합계는 다음 달', () async {
      await transactions.addTransaction(tx(type: '수입', amount: 1000000, category: '월급'));
      await transactions.addTransaction(
        tx(type: '지출', amount: 50000, budgetCategoryId: living, date: nextMonth),
      );

      final h = await home.getHome(now.year, now.month);
      expect(h.categories.single.used, 50000); // 이번 달 예산에서 빠짐
      expect(h.totalExpense, 0); // 지출 합계는 날짜 기준이라 이번 달엔 없음

      final next = await home.getHome(nextMonth.year, nextMonth.month);
      expect(next.totalExpense, 50000); // 다음 달 목록·합계에는 보임
      expect(next.categories.single.used, 0); // 다음 달 예산에서는 안 빠짐
      expect(next.categories.single.carryover, 700000 - 50000); // 이번 달 남은 돈이 넘어감

      final listed = (await transactions.getMonthlyTransactions(
        nextMonth.year,
        nextMonth.month,
      )).single;
      expect(listed.budgetMonthIfDifferent, DateTime(now.year, now.month));
    });

    test('지난 날짜로 넣은 지출은 그 날짜의 달 예산 (지금까지와 같음)', () async {
      final lastMonth = DateTime(now.year, now.month - 1, 10);
      await transactions.addTransaction(
        tx(type: '지출', amount: 7000, budgetCategoryId: living, date: lastMonth),
      );
      final last = await home.getHome(lastMonth.year, lastMonth.month);
      expect(last.categories.single.used, 7000);
      expect((await home.getHome(now.year, now.month)).categories.single.used, 0);
      final listed = (await transactions.getMonthlyTransactions(
        lastMonth.year,
        lastMonth.month,
      )).single;
      expect(listed.budgetMonthIfDifferent, isNull);
    });

    test('지난달에 미리 넣은 이번 달 지출은 지난달 예산에 반영됨', () async {
      final lastMonthDay = DateTime(now.year, now.month - 1, 20);
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              title: '미리 넣음',
              amount: 9000,
              type: '지출',
              category: '식비',
              budgetCategoryId: Value(living),
              date: today,
              createdAt: Value(lastMonthDay), // 지난달에 입력
            ),
          );
      expect((await home.getHome(now.year, now.month)).categories.single.used, 0);
      final last = DateTime(now.year, now.month - 1);
      expect((await home.getHome(last.year, last.month)).categories.single.used, 9000);
    });
  });

  group('수입·지출 카테고리', () {
    test('기본 목록이 들어가 있고, 추가·이름 변경·삭제 규칙', () async {
      expect((await entries.getCategories('수입')).map((c) => c.name), ['월급', '용돈', '기타']);
      expect((await entries.getCategories('지출')).first.name, '식비');

      await entries.addCategory('지출', '병원');
      expect((await entries.getCategories('지출')).last.name, '병원');
      await expectLater(
        () => entries.addCategory('지출', '병원'),
        throwsAppException('이미 있는 카테고리예요.'),
      );
      await entries.addCategory('수입', '병원'); // 종류가 다르면 같은 이름 가능

      final hospital = (await entries.getCategories('지출')).last;
      await entries.renameCategory(hospital.id, '의료');
      expect((await entries.getCategories('지출')).last.name, '의료');

      await entries.deleteCategory(hospital.id);
      expect((await entries.getCategories('지출')).any((c) => c.name == '의료'), false);
    });

    test('순서 바꾸기: 그 순서대로 목록이 나오고, 다른 종류 id가 섞이면 거절', () async {
      final expense = await entries.getCategories('지출');
      final reversed = expense.reversed.map((c) => c.id).toList();
      await entries.reorderCategories('지출', reversed);
      expect((await entries.getCategories('지출')).map((c) => c.id), reversed);
      expect((await entries.getCategories('수입')).first.name, '월급'); // 수입은 그대로

      final income = await entries.getCategories('수입');
      await expectLater(
        () => entries.reorderCategories('지출', [...reversed.skip(1), income.first.id]),
        throwsAppException('카테고리 목록이 바뀌었어요. 화면을 새로고침한 뒤 다시 시도해주세요.'),
      );
    });

    test('종류마다 최소 1개 유지', () async {
      final income = await entries.getCategories('수입');
      for (final c in income.skip(1)) {
        await entries.deleteCategory(c.id);
      }
      await expectLater(
        () => entries.deleteCategory(income.first.id),
        throwsAppException('수입 카테고리는 최소 1개 있어야 합니다.'),
      );
    });
  });

  group('통계', () {
    test('카테고리별 지출은 큰 순, 1년 추이는 월별 수입 - 지출', () async {
      final living = (await db.select(db.budgetCategories).get()).single.id;
      await transactions.addTransaction(tx(type: '수입', amount: 300000, category: '월급'));
      await transactions.addTransaction(
        tx(type: '지출', amount: 10000, category: '교통', budgetCategoryId: living),
      );
      await transactions.addTransaction(
        tx(type: '지출', amount: 30000, category: '식비', budgetCategoryId: living),
      );
      await transactions.addTransaction(
        tx(type: '지출', amount: 5000, category: '식비', budgetCategoryId: living),
      );

      final c = await stats.getCategoryStats(now.year, now.month);
      expect(c.totalExpense, 45000);
      expect(c.categories.map((x) => '${x.category}:${x.amount}'), [
        '식비:35000',
        '교통:10000',
      ]);

      final y = await stats.getYearlyStats(now.year);
      expect(y.months.length, 12);
      final m = y.months[now.month - 1];
      expect(m.income, 300000);
      expect(m.expense, 45000);
      expect(m.saved, 255000);
      expect(y.totalSaved, 255000); // 자동 저축·투자는 수입·지출이 아니라 모은 돈 계산에 안 들어감
    });
  });

  test('백업 v2: 수입·지출 카테고리와 꺼내 쓴 지출 출처까지 되살림', () async {
    await entries.addCategory('지출', '병원');
    await transactions.addTransaction(
      tx(type: '지출', amount: 7000, category: '병원', fundSource: '투자'),
    );
    final json = await BackupService(db).exportJson();

    final other = AppDatabase(NativeDatabase.memory());
    addTearDown(other.close);
    await BackupService(other).importJson(json);

    expect(
      (await LocalEntryCategoryRepository(other).getCategories('지출')).last.name,
      '병원',
    );
    final restored = await LocalTransactionRepository(
      other,
    ).getMonthlyTransactions(now.year, now.month);
    expect(restored.single.fundSource, '투자');
  });

  test('마이그레이션: v1 DB를 열면 기존 데이터는 그대로, fund_source 칸과 기본 카테고리가 추가됨', () async {
    final dir = await Directory.systemTemp.createTemp('moa_migration');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/moa.sqlite');

    // 1) v1 상태의 DB 파일 만들기: 지금 구조로 만든 뒤 v2에서 추가한 것을 지우고 버전을 1로
    final v1 = AppDatabase(NativeDatabase(file));
    await LocalSetup(v1).createInitial(
      categories: [(name: '생활비', includeInDaily: true, ratio: 70)],
      savingRatio: 20,
      investRatio: 10,
    );
    await LocalTransactionRepository(
      v1,
    ).addTransaction(tx(type: '수입', amount: 1000000, category: '월급'));
    await v1.customStatement('DROP TABLE entry_categories');
    await v1.customStatement('DROP TABLE asset_entries'); // v3 이후에 추가한 테이블도 없던 때로
    await v1.customStatement('DROP TABLE assets');
    await v1.customStatement('ALTER TABLE transactions DROP COLUMN fund_source');
    await v1.customStatement('PRAGMA user_version = 1');
    await v1.close();

    // 2) 새 앱(v2)이 같은 파일을 열면 onUpgrade 실행
    final v2 = AppDatabase(NativeDatabase(file));
    addTearDown(v2.close);
    final list = await LocalTransactionRepository(
      v2,
    ).getMonthlyTransactions(now.year, now.month);
    expect(list.length, 1); // 수입 그대로
    expect(
      (await LocalEntryCategoryRepository(v2).getCategories('지출')).length,
      8,
    ); // 기본 지출 카테고리

    // 새 칸도 사용 가능
    await LocalTransactionRepository(
      v2,
    ).addTransaction(tx(type: '지출', amount: 1000, fundSource: '저축'));
    expect(
      (await LocalTransactionRepository(
        v2,
      ).getMonthlyTransactions(now.year, now.month)).length,
      2,
    );
  });
}
