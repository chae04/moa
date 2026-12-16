// [역할] 내 자산(예금, 적금, 파킹통장)과 입출금의 로컬 구현
// - 자산 규칙: 이름 1~20자, 금리 0~100(%), 만기일은 개설일 이후. 파킹통장은 만기·복리 없음 (저장할 때 정리)
// - 현재 금액은 입출금 내역(asset_entries) 합계
// - 입금 출처
//   - 봉투: 저축 계좌는 저축 거래(출처 = 저축 봉투), 투자 계좌는 투자 거래(출처 = 투자 봉투)를 같이 만듦
//   - 예산 카테고리: 같은 유형의 거래(출처 = 그 카테고리)를 같이 만듦 → 그 카테고리 사용액에 들어감
//   - 예산 밖: 내역만 (이자, 다른 통장에서 옮긴 돈 등)
// - 출금: 지출로 쓰기(지출 거래를 같이 만듦, 출처 = 자산) 또는 예산 밖(해지·이체 등, 내역만)
// - 옮기기: 보내는 자산 − / 받는 자산 + 내역 두 개 (transfer_peer_id로 짝). 거래는 만들지 않음
// - 예산 채우기: 자산 − 내역 하나 + 채운 곳(fill_category_id 또는 fill_envelope). 거래는 만들지 않음
//   → 홈이 그 달 그 예산에 더함 (LocalHomeRepository)
// - 거래와 내역은 하나의 트랜잭션으로 같이 저장. 거래를 지우면 내역도 DB가 지움 (ON DELETE CASCADE)
// - 규칙을 어기면 AppException(한글 문구)을 던진다.

import 'package:drift/drift.dart';
import 'package:moa/data/app_exception.dart';
import 'package:moa/data/local/app_database.dart';
import 'package:moa/data/local/local_transaction_repository.dart';
import 'package:moa/data/repositories.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/utils/format.dart';
import 'package:moa/utils/interest.dart' show addMonths, monthlyDueCount;

class LocalAssetRepository implements AssetRepository {
  final AppDatabase _db;
  LocalAssetRepository(this._db);

  @override
  Future<List<AssetModel>> getAssets() async {
    final rows =
        await (_db.select(_db.assets)..orderBy([
              // 만기가 있는 자산 먼저(만기 가까운 순), 만기 없는 자산은 뒤에(만든 순)
              (a) => OrderingTerm(expression: a.maturityAt.isNull()),
              (a) => OrderingTerm.asc(a.maturityAt),
              (a) => OrderingTerm.asc(a.id),
            ]))
            .get();
    final entries = await _entriesByAsset(null);
    return rows.map((r) => _toModel(r, entries[r.id] ?? const [])).toList();
  }

  @override
  Future<AssetModel> getAsset(int id) async {
    final row = await _find(id);
    final entries = await _entriesByAsset(id);
    return _toModel(row, entries[id] ?? const []);
  }

  @override
  Future<void> addAsset(
    AssetModel asset, {
    int initialAmount = 0,
    int? initialCount,
  }) async {
    final v = _validate(asset);
    if (initialAmount < 0) throw const AppException('금액은 0원 이상이어야 합니다.');
    _validateCount(v, initialCount);

    await _db.transaction(() async {
      final id = await _db
          .into(_db.assets)
          .insert(
            AssetsCompanion.insert(
              name: v.name,
              openedAt: v.openedAt,
              maturityAt: Value(v.maturityAt),
              interestRate: Value(v.interestRate),
              memo: Value(v.memo),
              kind: Value(v.kind),
              interestType: Value(v.interestType),
              taxType: Value(v.taxType),
            ),
          );
      await _insertInitialEntries(id, v, initialAmount, initialCount);
    });
  }

  @override
  Future<void> updateAsset(
    AssetModel asset, {
    int? initialAmount,
    int? initialCount,
  }) async {
    await _find(asset.id);
    final v = _validate(asset);
    if (initialAmount != null) {
      if (initialAmount < 0) throw const AppException('금액은 0원 이상이어야 합니다.');
      _validateCount(v, initialCount);
      // 초기 금액을 바꾼 뒤의 현재 금액 = 지금 금액 − 지금 초기 금액 + 새 초기 금액
      final current = await getAsset(asset.id);
      if (current.balance - current.initialAmount + initialAmount < 0) {
        throw const AppException('이미 출금한 돈이 있어서 초기 금액을 이보다 적게 할 수 없어요.');
      }
    }

    await _db.transaction(() async {
      await (_db.update(_db.assets)..where((a) => a.id.equals(asset.id))).write(
        AssetsCompanion(
          name: Value(v.name),
          openedAt: Value(v.openedAt),
          maturityAt: Value(v.maturityAt),
          interestRate: Value(v.interestRate),
          memo: Value(v.memo),
          kind: Value(v.kind),
          interestType: Value(v.interestType),
          taxType: Value(v.taxType),
          updatedAt: Value(DateTime.now()),
        ),
      );
      if (initialAmount != null) {
        // 초기 금액 내역을 지우고 새 값으로 다시 만듦 (개설일·횟수가 바뀌었을 수도 있으므로)
        await (_db.delete(
          _db.assetEntries,
        )..where((e) => e.assetId.equals(asset.id) & e.isInitial.equals(true))).go();
        await _insertInitialEntries(asset.id, v, initialAmount, initialCount);
      }
    });
  }

  @override
  Future<void> deleteAsset(int id) async {
    await _find(id);
    // 입출금 내역은 DB가 같이 지움 (asset_id ON DELETE CASCADE). 연결됐던 거래는 남음
    await (_db.delete(_db.assets)..where((a) => a.id.equals(id))).go();
  }

  @override
  Future<void> deposit({
    required int assetId,
    required int amount,
    required DateTime date,
    required DepositSource source,
    String? memo,
  }) async {
    final asset = await _find(assetId);
    final day = _validateEntry(asset, amount, date, memo);

    // 저축 계좌는 저축 거래·저축 봉투, 투자 계좌는 투자 거래·투자 봉투
    final type = AssetKind.envelopeOf(asset.kind);
    await _db.transaction(() async {
      int? transactionId;
      if (source.type != DepositSource.outside.type) {
        // 예산에서 가져오는 입금: 저축 거래를 같이 만듦
        int? categoryId;
        if (source.type == 'category') {
          categoryId = source.budgetCategoryId;
          await _requireActiveCategory(categoryId);
        }
        transactionId = await _db
            .into(_db.transactions)
            .insert(
              TransactionsCompanion.insert(
                title: _title(asset.name),
                amount: amount,
                type: type,
                category: type,
                budgetCategoryId: Value(categoryId),
                // 봉투에서 가져오면 출처 = 봉투 이름('저축'/'투자'). 카테고리에서 가져오면 null
                fundSource: Value(categoryId == null ? type : null),
                date: day,
                memo: Value(_blankToNull(memo)),
              ),
            );
      }
      await _insertEntry(
        assetId,
        day,
        amount,
        transactionId: transactionId,
        // 예산 밖 입금은 내역에 설명을 남김 (없으면 화면에서 "예산 밖 입금")
        memo: transactionId == null ? _blankToNull(memo) : null,
      );
    });
  }

  @override
  Future<void> withdraw({
    required int assetId,
    required int amount,
    required DateTime date,
    String? expenseCategory,
    String? memo,
  }) async {
    final asset = await _find(assetId);
    final day = _validateEntry(asset, amount, date, memo);
    final balance = await _balance(assetId);
    if (amount > balance) {
      throw AppException('현재 금액(${formatWon(balance)})보다 많이 뺄 수 없어요.');
    }
    final category = expenseCategory?.trim();
    if (category != null) {
      if (category.isEmpty) throw const AppException('지출 카테고리를 선택해주세요.');
      if (category.length > 10) throw const AppException('카테고리가 너무 깁니다.');
    }

    await _db.transaction(() async {
      int? transactionId;
      if (category != null) {
        // 지출로 쓰기: 지출 거래를 같이 만듦 (출처 = 자산 → 예산 카테고리 사용액에는 안 들어감)
        transactionId = await _db
            .into(_db.transactions)
            .insert(
              TransactionsCompanion.insert(
                title: _title(asset.name),
                amount: amount,
                type: LocalTransactionRepository.expense,
                category: category,
                fundSource: const Value(LocalTransactionRepository.asset),
                date: day,
                memo: Value(_blankToNull(memo)),
              ),
            );
      }
      await _insertEntry(
        assetId,
        day,
        -amount,
        transactionId: transactionId,
        memo: transactionId == null ? _blankToNull(memo) : null,
      );
    });
  }

  @override
  Future<void> transfer({
    required int fromAssetId,
    required int toAssetId,
    required int amount,
    required DateTime date,
    String? memo,
  }) async {
    if (fromAssetId == toAssetId) throw const AppException('같은 자산으로는 옮길 수 없어요.');
    final from = await _find(fromAssetId);
    final to = await _find(toAssetId);
    final day = _validateEntry(from, amount, date, memo);
    final balance = await _balance(fromAssetId);
    if (amount > balance) {
      throw AppException('현재 금액(${formatWon(balance)})보다 많이 옮길 수 없어요.');
    }
    if (day.isBefore(to.openedAt)) {
      throw const AppException('받는 자산의 개설일 전 날짜는 고를 수 없어요.');
    }

    final note = _blankToNull(memo);
    await _db.transaction(() async {
      final outId = await _insertEntry(fromAssetId, day, -amount, memo: note);
      final inId = await _insertEntry(toAssetId, day, amount, memo: note);
      // 서로를 짝으로 연결 (두 번째 내역을 넣어야 id를 알 수 있어서 넣은 뒤에 기록)
      await (_db.update(_db.assetEntries)..where((e) => e.id.equals(outId))).write(
        AssetEntriesCompanion(transferPeerId: Value(inId)),
      );
      await (_db.update(_db.assetEntries)..where((e) => e.id.equals(inId))).write(
        AssetEntriesCompanion(transferPeerId: Value(outId)),
      );
    });
  }

  @override
  Future<void> fillBudget({
    required int assetId,
    required int amount,
    required DateTime date,
    int? categoryId,
    String? envelope,
    String? memo,
  }) async {
    final asset = await _find(assetId);
    final day = _validateEntry(asset, amount, date, memo);
    if ((categoryId == null) == (envelope == null)) {
      throw const AppException('채울 예산을 하나 골라주세요.');
    }
    if (envelope != null &&
        envelope != LocalTransactionRepository.saving &&
        envelope != LocalTransactionRepository.invest) {
      throw const AppException('채울 봉투는 저축 또는 투자여야 합니다.');
    }
    if (categoryId != null) await _requireActiveCategory(categoryId);
    final balance = await _balance(assetId);
    if (amount > balance) {
      throw AppException('현재 금액(${formatWon(balance)})보다 많이 채울 수 없어요.');
    }

    await _db
        .into(_db.assetEntries)
        .insert(
          AssetEntriesCompanion.insert(
            assetId: assetId,
            date: day,
            amount: -amount,
            memo: Value(_blankToNull(memo)),
            fillCategoryId: Value(categoryId),
            fillEnvelope: Value(envelope),
          ),
        );
  }

  @override
  Future<void> deleteEntry(int entryId) async {
    final entry = await (_db.select(
      _db.assetEntries,
    )..where((e) => e.id.equals(entryId))).getSingleOrNull();
    if (entry == null) throw const AppException('입출금 내역을 찾을 수 없습니다.');

    final transactionId = entry.transactionId;
    final peerId = entry.transferPeerId;
    if (peerId != null) {
      // 옮기기: 보낸 쪽과 받은 쪽을 같이 지움 (한쪽만 지우면 돈이 생기거나 사라짐)
      await (_db.delete(
        _db.assetEntries,
      )..where((e) => e.id.isIn([entryId, peerId]))).go();
    } else if (transactionId == null) {
      await (_db.delete(_db.assetEntries)..where((e) => e.id.equals(entryId))).go();
    } else {
      // 거래를 지우면 내역은 DB가 같이 지움 (transaction_id ON DELETE CASCADE)
      await (_db.delete(_db.transactions)..where((t) => t.id.equals(transactionId))).go();
    }
  }

  @override
  Future<void> updateEntry(int entryId, AssetEntryInput input) async {
    // 바깥 트랜잭션 안에서 지우고 다시 넣음 (안쪽 deposit 등의 트랜잭션은 drift가 중첩으로 처리)
    // → 새 값이 규칙에 어긋나 예외가 나면 지운 것까지 모두 되돌아감
    await _db.transaction(() async {
      await deleteEntry(entryId);
      switch (input.kind) {
        case 'deposit':
          await deposit(
            assetId: input.assetId,
            amount: input.amount,
            date: input.date,
            source: input.source!,
            memo: input.memo,
          );
        case 'withdraw':
          await withdraw(
            assetId: input.assetId,
            amount: input.amount,
            date: input.date,
            expenseCategory: input.expenseCategory,
            memo: input.memo,
          );
        case 'fill':
          await fillBudget(
            assetId: input.assetId,
            amount: input.amount,
            date: input.date,
            categoryId: input.fillCategoryId,
            envelope: input.fillEnvelope,
            memo: input.memo,
          );
        case 'transfer':
          await transfer(
            fromAssetId: input.assetId,
            toAssetId: input.toAssetId!,
            amount: input.amount,
            date: input.date,
            memo: input.memo,
          );
        default:
          throw const AppException('입출금 종류가 올바르지 않습니다.');
      }
    });
  }

  // ---- 내부 도우미 ----

  static AssetModel _toModel(AssetRow r, List<AssetEntryModel> entries) => AssetModel(
    id: r.id,
    name: r.name,
    openedAt: r.openedAt,
    maturityAt: r.maturityAt,
    interestRate: r.interestRate,
    memo: r.memo,
    kind: r.kind,
    interestType: r.interestType,
    taxType: r.taxType,
    entries: entries,
  );

  // 입출금 내역을 자산별로 (assetId가 null이면 전체). 연결된 거래·카테고리 이름으로 표시 문구를 만듦
  Future<Map<int, List<AssetEntryModel>>> _entriesByAsset(int? assetId) async {
    final query =
        _db.select(_db.assetEntries).join([
          leftOuterJoin(
            _db.transactions,
            _db.transactions.id.equalsExp(_db.assetEntries.transactionId),
          ),
          leftOuterJoin(
            _db.budgetCategories,
            _db.budgetCategories.id.equalsExp(_db.transactions.budgetCategoryId),
          ),
        ])..orderBy([
          OrderingTerm.asc(_db.assetEntries.date),
          OrderingTerm.asc(_db.assetEntries.id),
        ]);
    if (assetId != null) query.where(_db.assetEntries.assetId.equals(assetId));

    final rows = await query.get();
    // 옮기기 내역의 짝이 있는 자산 이름 (짝 내역 id → 자산 이름)
    final peerIds = [
      for (final row in rows) ?row.readTable(_db.assetEntries).transferPeerId,
    ];
    final peerAssets = await _assetsOfEntries(peerIds);
    // 예산 채우기 내역에 보여 줄 카테고리 이름 (삭제된 카테고리도)
    final categoryNames = {
      for (final c in await _db.select(_db.budgetCategories).get()) c.id: c.name,
    };

    final map = <int, List<AssetEntryModel>>{};
    for (final row in rows) {
      final e = row.readTable(_db.assetEntries);
      final t = row.readTableOrNull(_db.transactions);
      final category = row.readTableOrNull(_db.budgetCategories);
      map
          .putIfAbsent(e.assetId, () => [])
          .add(
            AssetEntryModel(
              id: e.id,
              date: e.date,
              amount: e.amount,
              transactionId: e.transactionId,
              isTransfer: e.transferPeerId != null,
              isInitial: e.isInitial,
              sourceLabel: _sourceLabel(e, t, category, peerAssets, categoryNames),
              memo: e.memo ?? t?.memo,
              budgetCategoryId: t?.budgetCategoryId,
              expenseCategory: t?.type == LocalTransactionRepository.expense
                  ? t?.category
                  : null,
              peerEntryId: e.transferPeerId,
              peerAssetId: peerAssets[e.transferPeerId]?.$1,
              fillCategoryId: e.fillCategoryId,
              fillEnvelope: e.fillEnvelope,
            ),
          );
    }
    return map;
  }

  // 내역 id들 → 그 내역이 속한 자산 (id, 이름)
  Future<Map<int, (int, String)>> _assetsOfEntries(List<int> entryIds) async {
    if (entryIds.isEmpty) return const {};
    final query = _db.select(_db.assetEntries).join([
      innerJoin(_db.assets, _db.assets.id.equalsExp(_db.assetEntries.assetId)),
    ])..where(_db.assetEntries.id.isIn(entryIds));
    return {
      for (final row in await query.get())
        row.readTable(_db.assetEntries).id: (
          row.readTable(_db.assets).id,
          row.readTable(_db.assets).name,
        ),
    };
  }

  // 내역 표시 문구
  static String _sourceLabel(
    AssetEntryRow e,
    TransactionRow? t,
    CategoryRow? category,
    Map<int, (int, String)> peerAssets,
    Map<int, String> categoryNames,
  ) {
    // 예산 채우기: "예산 채우기 → 생활비" / "예산 채우기 → 저축 봉투" (+ 메모)
    if (e.fillCategoryId != null || e.fillEnvelope != null) {
      final target = e.fillEnvelope != null
          ? '${e.fillEnvelope} 봉투'
          : (categoryNames[e.fillCategoryId] ?? '예산');
      final label = '예산 채우기 → $target';
      return e.memo == null ? label : '$label · ${e.memo}';
    }
    final peerId = e.transferPeerId;
    if (peerId != null) {
      // 옮기기: "옮김 → 예금" / "옮김 ← 적금" (+ 메모). 짝 자산을 지웠으면 이름 대신 "다른 자산"
      final other = peerAssets[peerId]?.$2 ?? '다른 자산';
      final label = e.amount < 0 ? '옮김 → $other' : '옮김 ← $other';
      return e.memo == null ? label : '$label · ${e.memo}';
    }
    if (t == null) return e.memo ?? (e.amount > 0 ? '예산 밖 입금' : '예산 밖 출금');
    if (t.type == LocalTransactionRepository.expense) return '지출 · ${t.category}';
    if (category != null) return '${category.name}에서';
    return '${t.type} 봉투에서'; // 저축 봉투 / 투자 봉투
  }

  // 초기 금액 내역 넣기 (예산과 무관, 거래 없음)
  Future<void> _insertInitialEntries(
    int assetId,
    AssetModel a,
    int total,
    int? count,
  ) async {
    for (final (date, amount) in _initialEntries(a, total, count)) {
      await _insertEntry(assetId, date, amount, memo: '초기 금액', isInitial: true);
    }
  }

  // 초기 금액 내역: 적금은 개설일부터 매달 count번으로 똑같이 나눔, 예금·파킹통장은 개설일에 한 번
  // - 예: 적금 160만 원을 3번 → 1/10 533,334 · 2/10 533,333 · 3/10 533,333 (나머지는 첫 내역에)
  // - count가 null이면 개설일부터 오늘까지의 납입일 수 (매달 빠짐없이 넣었다고 봄)
  static List<(DateTime, int)> _initialEntries(AssetModel a, int total, int? count) {
    if (total <= 0) return const [];
    if (a.kind != AssetKind.installment) return [(a.openedAt, total)];
    final n = count ?? monthlyDueCount(a.openedAt, DateTime.now());
    final each = total ~/ n;
    final rest = total - each * n;
    return [
      for (var i = 0; i < n; i++) (addMonths(a.openedAt, i), each + (i == 0 ? rest : 0)),
    ];
  }

  // 횟수 검사: 1 이상, 개설일부터 오늘까지의 납입일 수 이하 (미래에 넣은 것으로 기록되지 않게)
  static void _validateCount(AssetModel a, int? count) {
    if (count == null || a.kind != AssetKind.installment) return;
    if (count < 1) throw const AppException('넣은 횟수는 1 이상이어야 합니다.');
    final max = monthlyDueCount(a.openedAt, DateTime.now());
    if (count > max) {
      throw AppException('개설일부터 오늘까지는 최대 $max번 넣을 수 있어요.');
    }
  }

  Future<int> _insertEntry(
    int assetId,
    DateTime date,
    int amount, {
    int? transactionId,
    String? memo,
    bool isInitial = false,
  }) => _db
      .into(_db.assetEntries)
      .insert(
        AssetEntriesCompanion.insert(
          assetId: assetId,
          date: dateOnly(date),
          amount: amount,
          transactionId: Value(transactionId),
          memo: Value(memo),
          isInitial: Value(isInitial),
        ),
      );

  // 입출금 공통 검사. 날짜는 0시로 돌려줌
  DateTime _validateEntry(AssetRow asset, int amount, DateTime date, String? memo) {
    if (amount <= 0) throw const AppException('금액은 0보다 커야 합니다.');
    final day = dateOnly(date);
    if (day.isBefore(asset.openedAt)) throw const AppException('개설일 전 날짜는 고를 수 없어요.');
    if ((memo ?? '').length > 255) throw const AppException('메모가 너무 깁니다.');
    return day;
  }

  Future<void> _requireActiveCategory(int? id) async {
    if (id == null) throw const AppException('예산 카테고리를 선택해주세요.');
    final active = await (_db.select(
      _db.budgetCategories,
    )..where((c) => c.id.equals(id) & c.isDeleted.equals(false))).getSingleOrNull();
    if (active == null) throw const AppException('카테고리를 찾을 수 없습니다.');
  }

  Future<int> _balance(int assetId) async {
    final sum = _db.assetEntries.amount.sum();
    final total =
        await (_db.selectOnly(_db.assetEntries)
              ..addColumns([sum])
              ..where(_db.assetEntries.assetId.equals(assetId)))
            .map((row) => row.read(sum))
            .getSingle();
    return total ?? 0;
  }

  // 규칙 검사 + 저장할 모양으로 정리 (이름·메모 앞뒤 공백 제거, 빈 메모는 null, 날짜는 0시)
  AssetModel _validate(AssetModel a) {
    final name = a.name.trim();
    if (name.isEmpty) throw const AppException('이름을 입력해주세요.');
    if (name.length > 20) throw const AppException('이름은 20자 이내로 입력해주세요.');
    final rate = a.interestRate;
    if (rate != null && (rate < 0 || rate > 100)) {
      throw const AppException('금리는 0~100% 사이로 입력해주세요.');
    }
    if (!AssetKind.all.contains(a.kind)) throw const AppException('종류를 골라주세요.');
    if (!InterestType.all.contains(a.interestType)) {
      throw const AppException('이자 방식은 단리 또는 복리여야 합니다.');
    }
    if (!TaxType.all.contains(a.taxType)) throw const AppException('과세 유형을 골라주세요.');
    final isParking = a.kind == AssetKind.parking;
    final isInvest = a.kind == AssetKind.invest;

    final opened = dateOnly(a.openedAt);
    // 파킹통장은 만기가 없음 (종류를 바꾸면서 남은 만기일은 지움)
    // 투자 계좌도 만기·이자를 다루지 않음
    final maturity = (isParking || isInvest || a.maturityAt == null)
        ? null
        : dateOnly(a.maturityAt!);
    if (maturity != null && maturity.isBefore(opened)) {
      throw const AppException('만기일은 개설일 이후여야 합니다.');
    }
    return AssetModel(
      id: a.id,
      name: name,
      openedAt: opened,
      maturityAt: maturity,
      interestRate: isInvest ? null : rate,
      memo: _blankToNull(a.memo),
      kind: a.kind,
      // 파킹통장은 한 달 예상 이자만 보여 주므로 단리로 고정
      interestType: isParking ? InterestType.simple : a.interestType,
      taxType: a.taxType,
    );
  }

  Future<AssetRow> _find(int id) async {
    final row = await (_db.select(
      _db.assets,
    )..where((a) => a.id.equals(id))).getSingleOrNull();
    if (row == null) throw const AppException('자산을 찾을 수 없습니다.');
    return row;
  }

  // 입출금으로 만드는 거래의 거래명 = 자산 이름 (자산 이름·거래명 모두 최대 20자라 자를 일 없음, 혹시 몰라 한 번 더)
  static String _title(String name) =>
      name.length > LocalTransactionRepository.maxTitleLength
      ? name.substring(0, LocalTransactionRepository.maxTitleLength)
      : name;

  static String? _blankToNull(String? s) {
    final t = s?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }
}
