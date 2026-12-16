// [역할] 자산 입금·출금 폼 (자산 상세 → 입금 / 출금)
// - 입금: 금액, 날짜, 가져올 곳(봉투 / 예산 카테고리 / 예산 밖), 메모
//   - 봉투는 저축 계좌면 저축 봉투, 투자 계좌면 투자 봉투
//   - 봉투·예산 카테고리면 저축(투자) 거래가 같이 만들어져 그 예산에서 빠짐
//   - 금액 칸 아래에 고른 봉투·카테고리에 그 달 남은 돈을 보여 줌
// - 출금: 금액, 날짜, 쓰는 곳(지출로 쓰기 + 지출 카테고리 / 다른 자산으로 옮기기 + 받는 자산 / 예산 밖 출금), 메모
//   - 지출로 쓰기면 지출 거래가 같이 만들어짐 (출처 = 이 자산)
//   - 옮기기는 거래 없이 이 자산 −, 받는 자산 + (상세의 [옮기기] 버튼은 이 모드로 바로 열림)
//   - 예산 채우기는 거래 없이 이 자산 −, 고른 예산 카테고리·봉투의 그 달 예산 + (금액 칸 아래에 그 예산 남은 돈)
// - 수정: entry를 넘기면 그 내역 값으로 채워서 열고, 저장하면 updateEntry (입금 ↔ 출금은 바꿀 수 없음)
//   옮기기 내역은 보내는 쪽 자산·내역으로 열어야 함 (상세 화면이 받는 쪽이면 짝으로 바꿔서 넘김)
// - 규칙(금액 > 0, 개설일 이후, 현재 금액 이하 출금)은 저장소가 검사

import 'package:flutter/material.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/constants/styles.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/models/budget_category_model.dart';
import 'package:moa/models/home_model.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/utils/format.dart';
import 'package:moa/widgets/date_pick_dialog.dart';
import 'package:moa/widgets/thousands_formatter.dart';

class AssetEntryFormScreen extends StatefulWidget {
  final AssetModel asset;
  final bool isDeposit; // true 입금, false 출금
  final bool startWithTransfer; // 출금 폼을 "다른 자산으로 옮기기"로 시작 (상세의 [옮기기] 버튼)
  final AssetEntryModel? entry; // 수정할 내역 (null이면 새로 넣기)
  const AssetEntryFormScreen({
    super.key,
    required this.asset,
    required this.isDeposit,
    this.startWithTransfer = false,
    this.entry,
  });

  @override
  State<AssetEntryFormScreen> createState() => _AssetEntryFormScreenState();
}

class _AssetEntryFormScreenState extends State<AssetEntryFormScreen> {
  // 드롭다운의 특별한 값 (실제 카테고리 id는 1부터라 겹치지 않음)
  static const int _envelope = -1; // 입금: 봉투 (저축 계좌 = 저축 봉투, 투자 계좌 = 투자 봉투)
  static const int _outside = -2; // 입금·출금 공통: 예산 밖
  static const int _spend = -3; // 출금: 지출로 쓰기
  static const int _transfer = -4; // 출금: 다른 자산으로 옮기기
  static const int _fill = -5; // 출금: 예산 채우기
  // 예산 채우기 대상 드롭다운의 특별한 값 (나머지는 예산 카테고리 id)
  static const int _fillSaving = -11; // 저축 봉투
  static const int _fillInvest = -12; // 투자 봉투

  final _amount = TextEditingController();
  final _memo = TextEditingController();
  DateTime _date = DateTime.now();
  late int _source; // 위 특별한 값 또는 예산 카테고리 id
  String? _expenseCategory; // 출금 → 지출로 쓰기일 때 지출 카테고리

  List<BudgetCategoryModel> _budgetCategories = [];
  List<String> _expenseCategories = [];
  List<AssetModel> _otherAssets = []; // 옮길 수 있는 다른 자산
  int? _targetAssetId; // 옮기기: 받는 자산
  int? _fillTarget; // 예산 채우기: 예산 카테고리 id 또는 _fillSaving / _fillInvest
  HomeModel? _home; // 고른 날짜가 있는 달의 홈 요약 (봉투·카테고리 남은 돈 표시용)
  bool _saving = false;

  bool get _isDeposit => widget.isDeposit;
  bool get _isEdit => widget.entry != null;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    if (entry != null) {
      _fillFrom(entry);
    } else {
      _source = _isDeposit ? _envelope : (widget.startWithTransfer ? _transfer : _spend);
      // 개설일이 미래인 자산이면 오늘 대신 개설일
      if (_date.isBefore(widget.asset.openedAt)) _date = widget.asset.openedAt;
    }
    _loadChoices();
    _loadHome(); // 입금·예산 채우기에서 남은 돈 표시
  }

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    super.dispose();
  }

  // 수정: 내역 값으로 입력칸 채우기
  void _fillFrom(AssetEntryModel entry) {
    _amount.text = formatNumber(entry.amount.abs());
    _date = entry.date;
    _memo.text = entry.memo ?? '';
    if (_isDeposit) {
      // 거래가 없으면 예산 밖, 카테고리가 있으면 그 카테고리, 아니면 봉투
      _source = entry.transactionId == null
          ? _outside
          : (entry.budgetCategoryId ?? _envelope);
    } else if (entry.isFill) {
      _source = _fill;
      _fillTarget =
          entry.fillCategoryId ??
          (entry.fillEnvelope == '투자' ? _fillInvest : _fillSaving);
    } else if (entry.isTransfer) {
      _source = _transfer;
      _targetAssetId = entry.peerAssetId;
    } else if (entry.transactionId != null) {
      _source = _spend;
      _expenseCategory = entry.expenseCategory;
    } else {
      _source = _outside;
    }
  }

  // 드롭다운 항목: 입금이면 예산 카테고리, 출금이면 지출 카테고리
  Future<void> _loadChoices() async {
    try {
      if (_isDeposit) {
        final categories = await AppRepositories.categories.getCategories();
        if (!mounted) return;
        setState(() => _budgetCategories = categories);
      } else {
        final expense = await AppRepositories.entryCategories.getCategories('지출');
        final assets = await AppRepositories.assets.getAssets();
        final categories = await AppRepositories.categories.getCategories(); // 예산 채우기 대상
        if (!mounted) return;
        setState(() {
          _budgetCategories = categories;
          _fillTarget ??= categories.isEmpty ? _fillSaving : categories.first.id;
          _expenseCategories = expense.map((c) => c.name).toList();
          // 수정하는 내역의 카테고리가 지금 목록에 없으면(이름 변경·삭제) 그 이름도 넣음 → 드롭다운 오류 방지
          final current = _expenseCategory;
          if (current != null && !_expenseCategories.contains(current)) {
            _expenseCategories.add(current);
          }
          _expenseCategory ??= _expenseCategories.isEmpty
              ? null
              : _expenseCategories.first;
          _otherAssets = assets.where((a) => a.id != widget.asset.id).toList();
          // 수정 중인 옮기기의 받는 자산이 목록에 있으면 그대로, 아니면 첫 번째
          if (!_otherAssets.any((a) => a.id == _targetAssetId)) {
            _targetAssetId = _otherAssets.isEmpty ? null : _otherAssets.first.id;
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage(errorMessage(e, '카테고리를 불러오지 못했어요.'));
    }
  }

  // 예산 반영 달: 고른 날짜의 달과 지금 달 중 이른 달 (미래 날짜로 넣으면 지금 달 예산에 반영)
  // (수정해도 내역을 지금 다시 만들므로 기준은 항상 지금)
  DateTime get _budgetMonth {
    final now = DateTime.now();
    final byDate = DateTime(_date.year, _date.month);
    final byNow = DateTime(now.year, now.month);
    return byNow.isBefore(byDate) ? byNow : byDate;
  }

  // 예산 반영 달의 홈 요약 (남은 돈 안내용이라 실패해도 조용히 넘어감)
  Future<void> _loadHome() async {
    try {
      final month = _budgetMonth;
      final home = await AppRepositories.home.getHome(month.year, month.month);
      if (!mounted) return;
      setState(() => _home = home);
    } catch (_) {
      if (mounted) setState(() => _home = null);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePickDialog(
      context,
      initialDate: _date,
      firstDate: widget.asset.openedAt, // 개설일 전으로는 넣고 뺄 수 없음
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
    );
    if (picked == null) return;
    setState(() => _date = picked);
    _loadHome(); // 달이 바뀌면 남은 돈도 그 달 것으로
  }

  Future<void> _save() async {
    final amount = int.tryParse(_amount.text.replaceAll(',', ''));
    if (amount == null || amount <= 0) {
      _showMessage('금액을 입력해주세요.');
      return;
    }

    // 옮기기인데 받을 자산이 없으면 저장 전에 안내
    if (!_isDeposit && _source == _transfer && _targetAssetId == null) {
      _showMessage('옮길 자산이 없어요. 자산 탭에서 자산을 먼저 추가해주세요.');
      return;
    }

    // 고른 값 → 입력값 하나로 (새로 넣기·수정 공통)
    final assetId = widget.asset.id;
    final AssetEntryInput input;
    if (_isDeposit) {
      input = AssetEntryInput.deposit(
        assetId: assetId,
        amount: amount,
        date: _date,
        source: switch (_source) {
          _envelope => DepositSource.envelope,
          _outside => DepositSource.outside,
          _ => DepositSource.category(_source),
        },
        memo: _memo.text,
      );
    } else if (_source == _fill) {
      final target = _fillTarget;
      if (target == null) {
        _showMessage('채울 예산을 골라주세요.');
        return;
      }
      input = AssetEntryInput.fill(
        assetId: assetId,
        amount: amount,
        date: _date,
        fillCategoryId: target > 0 ? target : null,
        fillEnvelope: target == _fillSaving
            ? '저축'
            : target == _fillInvest
            ? '투자'
            : null,
        memo: _memo.text,
      );
    } else if (_source == _transfer) {
      input = AssetEntryInput.transfer(
        assetId: assetId,
        toAssetId: _targetAssetId!,
        amount: amount,
        date: _date,
        memo: _memo.text,
      );
    } else {
      input = AssetEntryInput.withdraw(
        assetId: assetId,
        amount: amount,
        date: _date,
        expenseCategory: _source == _spend ? _expenseCategory : null,
        memo: _memo.text,
      );
    }

    setState(() => _saving = true);
    try {
      final repo = AppRepositories.assets;
      final entry = widget.entry;
      if (entry != null) {
        await repo.updateEntry(entry.id, input);
      } else {
        switch (input.kind) {
          case 'deposit':
            await repo.deposit(
              assetId: assetId,
              amount: amount,
              date: _date,
              source: input.source!,
              memo: input.memo,
            );
          case 'fill':
            await repo.fillBudget(
              assetId: assetId,
              amount: amount,
              date: _date,
              categoryId: input.fillCategoryId,
              envelope: input.fillEnvelope,
              memo: input.memo,
            );
          case 'transfer':
            await repo.transfer(
              fromAssetId: assetId,
              toAssetId: input.toAssetId!,
              amount: amount,
              date: _date,
              memo: input.memo,
            );
          default:
            await repo.withdraw(
              assetId: assetId,
              amount: amount,
              date: _date,
              expenseCategory: input.expenseCategory,
              memo: input.memo,
            );
        }
      }
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage(errorMessage(e, '저장에 실패했어요.'));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // 출처(입금) / 쓰는 곳(출금) 드롭다운 항목
  List<DropdownMenuItem<int>> get _sourceItems {
    DropdownMenuItem<int> item(int value, String label) => DropdownMenuItem(
      value: value,
      child: Text(label, style: TextStyle(fontSize: 14)),
    );
    if (_isDeposit) {
      return [
        item(_envelope, '$_envelopeName 봉투'),
        for (final c in _budgetCategories) item(c.id, c.name),
        // 수정하는 내역의 카테고리가 지워졌으면 목록에 없음 → 그 항목을 하나 더 (드롭다운 오류 방지)
        if (_source > 0 && !_budgetCategories.any((c) => c.id == _source))
          item(_source, '${widget.entry?.sourceLabel ?? '카테고리'} (삭제됨)'),
        item(_outside, '예산 밖 (이자, 다른 통장 등)'),
      ];
    }
    return [
      item(_spend, '지출로 쓰기'),
      item(_transfer, '다른 자산으로 옮기기'),
      item(_fill, '예산 채우기 (부족한 예산에 보태기)'),
      item(_outside, '예산 밖 출금 (해지, 이체 등)'),
    ];
  }

  // 이 자산에 입금할 때 쓰는 봉투 이름: 투자 계좌는 '투자', 나머지는 '저축'
  String get _envelopeName => AssetKind.envelopeOf(widget.asset.kind);

  // 금액 칸 아래: 고른 봉투·카테고리에 그 달 남은 돈 (입금일 때만. 예산 밖이거나 못 읽었으면 null)
  String? get _remainingHelp {
    final home = _home;
    if (home == null) return null;
    // 입금: 가져올 봉투·카테고리 / 예산 채우기: 채울 봉투·카테고리. 그 밖(예산 밖, 지출, 옮기기)은 없음
    final int target;
    if (_isDeposit && _source != _outside) {
      target = _source == _envelope
          ? (_envelopeName == '투자' ? _fillInvest : _fillSaving)
          : _source;
    } else if (!_isDeposit && _source == _fill && _fillTarget != null) {
      target = _fillTarget!;
    } else {
      return null;
    }

    final String name;
    final int remaining;
    if (target == _fillSaving) {
      name = '저축 봉투';
      remaining = home.savingEnvelope.remaining;
    } else if (target == _fillInvest) {
      name = '투자 봉투';
      remaining = home.investEnvelope.remaining;
    } else {
      final matches = home.categories.where((c) => c.categoryId == target);
      if (matches.isEmpty) return null;
      name = matches.first.name;
      remaining = matches.first.remaining;
    }
    return '${_budgetMonth.month}월 $name 남은 돈 ${formatWon(remaining)}';
  }

  // 출처 아래 한 줄 설명
  String get _sourceHelp {
    if (_isDeposit) {
      if (_source == _envelope) return '$_envelopeName 봉투에서 빠지고 $_envelopeName 거래가 기록돼요';
      if (_source == _outside) return '예산에서 빠지지 않아요. 메모에 이유를 적어 두세요';
      return '이 예산 카테고리에서 빠지고 $_envelopeName 거래가 기록돼요';
    }
    if (_source == _spend) return '지출 거래가 같이 기록돼요 (예산 카테고리에서는 빠지지 않음)';
    if (_source == _transfer) return '가계부에는 기록되지 않고, 이 자산에서 빠져 고른 자산에 들어가요';
    if (_source == _fill) return '가계부에는 기록되지 않고, 고른 예산이 ${_budgetMonth.month}월에 그만큼 늘어나요';
    return '가계부에는 기록되지 않고 자산 금액만 줄어요';
  }

  @override
  Widget build(BuildContext context) {
    final title = _isDeposit
        ? '입금'
        : _source == _transfer
        ? '옮기기'
        : _source == _fill
        ? '예산 채우기'
        : '출금';
    final heading = _isEdit ? '$title 수정' : title;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag, // 스크롤하면 키보드 내림
                padding: const EdgeInsets.fromLTRB(32, 40, 32, 16),
                children: [
                  Text(
                    '${widget.asset.name} $heading',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 6),
                  Text(
                    '현재 금액 ${formatWon(widget.asset.balance)}',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                  ),
                  SizedBox(height: 32),

                  // 금액
                  TextField(
                    controller: _amount,
                    decoration: inputDecoration(
                      '금액',
                    ).copyWith(suffixText: '원', helperText: _remainingHelp),
                    keyboardType: TextInputType.number,
                    inputFormatters: [ThousandsFormatter()],
                    autofocus: _amount.text.isEmpty,
                  ),
                  SizedBox(height: 20),

                  // 날짜
                  GestureDetector(
                    onTap: _pickDate,
                    child: InputDecorator(
                      decoration: inputDecoration('날짜'),
                      child: Text(formatDate(_date), style: TextStyle(fontSize: 14)),
                    ),
                  ),
                  SizedBox(height: 20),

                  // 출처 / 쓰는 곳
                  DropdownButtonFormField<int>(
                    onTap: () => FocusScope.of(context).unfocus(), // 열기 전에 키보드 내림
                    // 카테고리 목록을 불러오면 항목이 바뀌므로 다시 그림
                    key: ValueKey('source-$_source-${_budgetCategories.length}'),
                    initialValue: _source,
                    decoration: inputDecoration(
                      _isDeposit ? '가져올 곳' : '쓰는 곳',
                    ).copyWith(helperText: _sourceHelp, helperMaxLines: 2),
                    dropdownColor: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    items: _sourceItems,
                    onChanged: (v) => setState(() => _source = v!),
                  ),
                  SizedBox(height: 20),

                  // 출금 → 지출로 쓰기: 지출 카테고리
                  // 출금 → 옮기기: 받는 자산
                  if (!_isDeposit && _source == _transfer) ...[
                    if (_otherAssets.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 20),
                        child: Text(
                          '옮길 다른 자산이 없어요. 자산 탭에서 먼저 추가해주세요.',
                          style: TextStyle(fontSize: 12, color: primaryColor),
                        ),
                      )
                    else ...[
                      DropdownButtonFormField<int>(
                        onTap: () => FocusScope.of(context).unfocus(), // 열기 전에 키보드 내림
                        key: ValueKey('target-$_targetAssetId'),
                        initialValue: _targetAssetId,
                        decoration: inputDecoration('받는 자산'),
                        dropdownColor: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        items: [
                          for (final a in _otherAssets)
                            DropdownMenuItem(
                              value: a.id,
                              child: Text(
                                '${a.name} (${formatWon(a.balance)})',
                                style: TextStyle(fontSize: 14),
                              ),
                            ),
                        ],
                        onChanged: (v) => setState(() => _targetAssetId = v),
                      ),
                      SizedBox(height: 20),
                    ],
                  ],

                  // 출금 → 예산 채우기: 채울 예산 (카테고리 + 저축·투자 봉투)
                  if (!_isDeposit && _source == _fill && _fillTarget != null) ...[
                    DropdownButtonFormField<int>(
                      onTap: () => FocusScope.of(context).unfocus(), // 열기 전에 키보드 내림
                      key: ValueKey('fill-$_fillTarget-${_budgetCategories.length}'),
                      initialValue: _fillTarget,
                      decoration: inputDecoration('채울 예산'),
                      dropdownColor: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      items: [
                        for (final c in _budgetCategories)
                          DropdownMenuItem(
                            value: c.id,
                            child: Text(c.name, style: TextStyle(fontSize: 14)),
                          ),
                        // 수정하는 내역의 카테고리가 지워졌으면 목록에 없음 → 항목을 하나 더 (드롭다운 오류 방지)
                        if (_fillTarget! > 0 &&
                            !_budgetCategories.any((c) => c.id == _fillTarget))
                          DropdownMenuItem(
                            value: _fillTarget,
                            child: Text('(삭제된 카테고리)', style: TextStyle(fontSize: 14)),
                          ),
                        DropdownMenuItem(
                          value: _fillSaving,
                          child: Text('저축 봉투', style: TextStyle(fontSize: 14)),
                        ),
                        DropdownMenuItem(
                          value: _fillInvest,
                          child: Text('투자 봉투', style: TextStyle(fontSize: 14)),
                        ),
                      ],
                      onChanged: (v) => setState(() => _fillTarget = v),
                    ),
                    SizedBox(height: 20),
                  ],

                  if (!_isDeposit && _source == _spend && _expenseCategory != null) ...[
                    DropdownButtonFormField<String>(
                      onTap: () => FocusScope.of(context).unfocus(), // 열기 전에 키보드 내림
                      key: ValueKey('expense-$_expenseCategory'),
                      initialValue: _expenseCategory,
                      decoration: inputDecoration('지출 카테고리'),
                      dropdownColor: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      items: [
                        for (final c in _expenseCategories)
                          DropdownMenuItem(
                            value: c,
                            child: Text(c, style: TextStyle(fontSize: 14)),
                          ),
                      ],
                      onChanged: (v) => setState(() => _expenseCategory = v),
                    ),
                    SizedBox(height: 20),
                  ],

                  // 메모
                  TextField(
                    controller: _memo,
                    maxLength: 255,
                    decoration: inputDecoration('메모 (선택, 255자)').copyWith(
                      counterText: '',
                      hintText: _source == _transfer
                          ? '예: 적금 만기 → 예금'
                          : _source == _fill
                          ? '예: 생활비 부족'
                          : _source == _outside
                          ? (_isDeposit ? '예: 이자' : '예: 만기 해지')
                          : null,
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),

            // 버튼 (다른 폼과 같은 모양)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 0, 32, 16),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: backColor,
                                strokeWidth: 2,
                              ),
                            )
                          : Text(_isEdit ? '저장' : title),
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text('돌아가기'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
