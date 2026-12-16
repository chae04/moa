// [역할] 거래의 로컬 구현 (서버 TransactionService를 Dart로 옮긴 뒤 봉투 방식으로 바꿈)
// - 저축·투자는 "봉투": 수입 × 비율만큼 예산이 생기고, 저축·투자 거래나 꺼내 쓴 지출이 봉투에서 빠진다
//   (2026-12-09부터 수입을 넣어도 자동 저축·투자 거래를 만들지 않음. 이전에 만들어진 자동 거래는 그대로 두고
//    수입을 지우면 같이 지워짐 = DB 외래키 ON DELETE CASCADE)
// - 출처(돈을 어디서 가져왔나): 예산 카테고리(budgetCategoryId) 또는 fundSource
//   - fundSource '저축'/'투자' = 그 봉투에서. 지출·저축은 저축 봉투, 지출·투자는 투자 봉투만 가능
//   - fundSource '자산' = 자산 탭에서 자산을 출금해 쓴 지출 (LocalAssetRepository만 만듦)
// - 수정 규칙: 자동 거래·자산 입출금 거래 수정 불가, 유형 변경 불가, 수입 금액 변경 불가
// - 저축·투자의 category는 유형 이름으로 고정, 수입은 출처 없음

import 'package:drift/drift.dart';
import 'package:moa/data/app_exception.dart';
import 'package:moa/data/local/app_database.dart';
import 'package:moa/data/repositories.dart';
import 'package:moa/models/transaction_model.dart';

class LocalTransactionRepository implements TransactionRepository {
  static const income = '수입';
  static const expense = '지출';
  static const saving = '저축';
  static const invest = '투자';
  static const asset = '자산'; // fundSource: 자산에서 출금해 쓴 지출
  static const maxTitleLength = 20; // 거래명 최대 글자 수 (입력칸 제목에도 표시)
  static const _types = {income, expense, saving, invest};

  final AppDatabase _db;
  LocalTransactionRepository(this._db);

  @override
  Future<List<TransactionModel>> getMonthlyTransactions(int year, int month) async {
    _validateYearMonth(year, month);
    final start = DateTime(year, month, 1);
    final end = DateTime(year, month + 1, 1); // 다음 달 1일 (13월이면 Dart가 다음 해 1월로 처리)
    return _load(
      _db.transactions.date.isBiggerOrEqualValue(start) &
          _db.transactions.date.isSmallerThanValue(end),
    );
  }

  // id로 여러 거래 읽기 (예산 봉투 내역처럼 날짜가 아닌 기준으로 고른 거래). 날짜 최신순
  Future<List<TransactionModel>> getByIds(List<int> ids) =>
      ids.isEmpty ? Future.value(const []) : _load(_db.transactions.id.isIn(ids));

  // 조건에 맞는 거래를 모델로 (날짜 최신순)
  // - 출처 카테고리 이름도 같이 (삭제된 카테고리여도 이름이 나오게 LEFT JOIN, 서버 LEFT JOIN FETCH와 같음)
  // - 자산 입출금 거래면 자산 이름도 같이 (내역 → 자산)
  Future<List<TransactionModel>> _load(Expression<bool> where) async {
    final query =
        _db.select(_db.transactions).join([
            leftOuterJoin(
              _db.budgetCategories,
              _db.budgetCategories.id.equalsExp(_db.transactions.budgetCategoryId),
            ),
            leftOuterJoin(
              _db.assetEntries,
              _db.assetEntries.transactionId.equalsExp(_db.transactions.id),
            ),
            leftOuterJoin(_db.assets, _db.assets.id.equalsExp(_db.assetEntries.assetId)),
          ])
          ..where(where)
          ..orderBy([
            OrderingTerm.desc(_db.transactions.date),
            OrderingTerm.desc(_db.transactions.id),
          ]);

    final rows = await query.get();
    return rows.map((row) {
      final t = row.readTable(_db.transactions);
      final category = row.readTableOrNull(_db.budgetCategories);
      final linkedAsset = row.readTableOrNull(_db.assets);
      return TransactionModel(
        id: t.id,
        title: t.title,
        amount: t.amount,
        type: t.type,
        category: t.category,
        budgetCategoryId: t.budgetCategoryId,
        budgetCategoryName: category?.name,
        date: t.date,
        memo: t.memo,
        sourceTransactionId: t.sourceTransactionId,
        fundSource: t.fundSource,
        assetName: linkedAsset?.name,
        assetKind: linkedAsset?.kind,
        createdAt: t.createdAt,
      );
    }).toList();
  }

  @override
  Future<void> addTransaction(TransactionModel transaction) async {
    _validateBasic(transaction);
    final fields = await _applyTypeRules(transaction, current: null);

    await _db
        .into(_db.transactions)
        .insert(
          TransactionsCompanion.insert(
            title: transaction.title.trim(),
            amount: transaction.amount,
            type: transaction.type,
            category: fields.category,
            budgetCategoryId: Value(fields.budgetCategoryId),
            fundSource: Value(fields.fundSource),
            date: dateOnly(transaction.date),
            memo: Value(transaction.memo),
          ),
        );
  }

  @override
  Future<void> updateTransaction(TransactionModel transaction) async {
    final current = await _find(transaction.id);

    if (current.sourceTransactionId != null) {
      throw const AppException('자동 생성된 거래는 수정할 수 없습니다.');
    }
    if (await _isAssetLinked(current.id)) {
      throw const AppException('자산 입출금 거래는 자산 탭의 입출금 내역에서 수정해주세요.');
    }
    if (current.type != transaction.type) {
      throw const AppException('기존 거래 유형 변경은 불가합니다.');
    }
    if (current.type == income && current.amount != transaction.amount) {
      throw const AppException('수입 금액 수정은 불가합니다.');
    }
    _validateBasic(transaction);
    final fields = await _applyTypeRules(transaction, current: current);
    final newDate = dateOnly(transaction.date);

    await _db.transaction(() async {
      await (_db.update(_db.transactions)..where((t) => t.id.equals(current.id))).write(
        TransactionsCompanion(
          title: Value(transaction.title.trim()),
          amount: Value(transaction.amount),
          category: Value(fields.category),
          budgetCategoryId: Value(fields.budgetCategoryId),
          fundSource: Value(fields.fundSource),
          date: Value(newDate),
          memo: Value(transaction.memo),
          updatedAt: Value(DateTime.now()),
        ),
      );
      // 수입 날짜가 바뀌면 (예전에 만들어진) 자동 거래도 같은 날짜로 이동
      if (current.type == income) {
        await (_db.update(_db.transactions)
              ..where((t) => t.sourceTransactionId.equals(current.id)))
            .write(TransactionsCompanion(date: Value(newDate)));
      }
    });
  }

  @override
  Future<void> deleteTransaction(int id) async {
    await _find(id);
    // 수입이면 예전 자동 거래, 자산 입출금 거래면 그 내역을 DB가 같이 지움 (ON DELETE CASCADE)
    await (_db.delete(_db.transactions)..where((t) => t.id.equals(id))).go();
  }

  // ---- 내부 도우미 ----

  void _validateYearMonth(int year, int month) {
    if (year < 2000 || year > 2100 || month < 1 || month > 12) {
      throw const AppException('조회할 연도와 월이 올바르지 않습니다.');
    }
  }

  // 서버 TransactionRequest의 검증 어노테이션과 같은 규칙
  void _validateBasic(TransactionModel t) {
    final title = t.title.trim();
    if (title.isEmpty) throw const AppException('거래명을 입력해주세요.');
    if (title.length > maxTitleLength) {
      throw const AppException('거래명은 20자 이내로 입력해주세요.');
    }
    if (t.amount <= 0) throw const AppException('금액은 0보다 커야 합니다.');
    if (!_types.contains(t.type)) {
      throw const AppException('거래 유형은 수입, 지출, 저축, 투자 중 하나여야 합니다.');
    }
    if ((t.memo ?? '').length > 255) throw const AppException('메모가 너무 깁니다.');
  }

  // 유형별 규칙에 맞는 category, budgetCategoryId, fundSource 정하기 (서버 applyRequest + 로컬 전용 출처)
  Future<({String category, int? budgetCategoryId, String? fundSource})> _applyTypeRules(
    TransactionModel t, {
    required TransactionRow? current,
  }) async {
    final String category;
    if (t.type == saving || t.type == invest) {
      category = t.type; // 저축·투자는 유형 이름으로 고정
    } else {
      if (t.category.trim().isEmpty) throw const AppException('카테고리를 입력해주세요.');
      if (t.category.length > 10) throw const AppException('카테고리가 너무 깁니다.');
      category = t.category;
    }

    if (t.type == income) {
      return (category: category, budgetCategoryId: null, fundSource: null); // 수입은 출처 없음
    }

    // 봉투에서 가져온 돈: 예산 카테고리 대신 fundSource
    final fundSource = t.fundSource;
    if (fundSource != null) {
      if (fundSource == asset) {
        // 수정하며 출처를 그대로 둔 경우만 통과 (자산 출금 지출은 자산 탭에서만 만듦)
        if (current?.fundSource == asset) {
          return (category: category, budgetCategoryId: null, fundSource: asset);
        }
        throw const AppException('자산에서 꺼내 쓰기는 자산 탭에서 출금해주세요.');
      }
      if (fundSource != saving && fundSource != invest) {
        throw const AppException('출처는 저축 또는 투자여야 합니다.');
      }
      // 저축 거래는 저축 봉투에서만, 투자 거래는 투자 봉투에서만 (지출은 둘 다 가능)
      if (t.type != expense && t.type != fundSource) {
        final subject = t.type == saving ? '저축은' : '투자는';
        throw AppException('$subject ${t.type} 봉투나 예산 카테고리에서만 가져올 수 있어요.');
      }
      return (category: category, budgetCategoryId: null, fundSource: fundSource);
    }

    final budgetCategoryId = t.budgetCategoryId;
    if (budgetCategoryId == null) throw const AppException('예산 카테고리를 선택해주세요.');

    // 출처를 안 바꿨으면 삭제된 카테고리여도 그대로 유지 (지난 거래를 고칠 때 출처가 사라지지 않게)
    if (current != null && current.budgetCategoryId == budgetCategoryId) {
      return (category: category, budgetCategoryId: budgetCategoryId, fundSource: null);
    }
    final active =
        await (_db.select(_db.budgetCategories)
              ..where((c) => c.id.equals(budgetCategoryId) & c.isDeleted.equals(false)))
            .getSingleOrNull();
    if (active == null) throw const AppException('카테고리를 찾을 수 없습니다.');
    return (category: category, budgetCategoryId: budgetCategoryId, fundSource: null);
  }

  Future<TransactionRow> _find(int id) async {
    final row = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) throw const AppException('거래를 찾을 수 없습니다.');
    return row;
  }

  // 자산 탭의 자산 입출금으로 만든 거래인지
  Future<bool> _isAssetLinked(int transactionId) async {
    final found =
        await (_db.select(_db.assetEntries)
              ..where((e) => e.transactionId.equals(transactionId))
              ..limit(1))
            .get();
    return found.isNotEmpty;
  }
}
