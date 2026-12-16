import 'package:flutter/material.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/models/budget_category_model.dart';
import 'package:moa/models/home_model.dart';
import 'package:moa/models/transaction_model.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/data/repositories.dart';
import 'package:moa/constants/styles.dart';
import 'package:moa/utils/format.dart';
import 'package:moa/widgets/date_pick_dialog.dart';
import 'package:moa/widgets/thousands_formatter.dart';

class TransactionFormScreen extends StatefulWidget {
  final TransactionModel? transaction; // null이면 새 거래 추가, 있으면 기존 거래 수정
  final String? type; // 거래 유형 (수입/지출/저축) - 유형 선택 화면에서 넘어올 때 사용
  final DateTime? date;
  const TransactionFormScreen({super.key, this.transaction, this.type, this.date});

  @override
  State<TransactionFormScreen> createState() => _TransactionScreenState();
}

class _TransactionScreenState extends State<TransactionFormScreen> {
  static const transactionTypes = ['수입', '지출', '저축', '투자']; // 수정 화면의 유형 표시용

  final transactionPrice = TextEditingController();
  final transactionName = TextEditingController();
  final transactionMemo = TextEditingController();
  final TransactionRepository _transactionService = AppRepositories.transactions;

  List<BudgetCategoryModel> budgetCategories = [];
  final CategoryRepository _budgetCategoryService = AppRepositories.categories;

  final _nameFocus = FocusNode();
  final _memoFocus = FocusNode();

  bool isLoading = false;

  // 수입·지출 카테고리 이름 목록 (마이페이지에서 관리). 불러오기 전에는 빈 목록
  List<String> incomeCategories = [];
  List<String> expenseCategories = [];
  bool entryCategoriesLoaded = false;

  // 선택된 유형에 맞는 카테고리 목록 반환
  // 수정하는 거래의 카테고리가 지금 목록에 없으면(이름을 바꿨거나 지움) 그 이름도 넣어 줌 → Dropdown 크래시 방지
  List<String> get currentCategoryList {
    final list = [
      ...(selectedTransactionType == '수입' ? incomeCategories : expenseCategories),
    ];
    if (selectedTransactionCategory.isNotEmpty &&
        !list.contains(selectedTransactionCategory)) {
      list.add(selectedTransactionCategory);
    }
    return list;
  }

  // 출처 드롭다운에서 봉투를 나타내는 특별한 값 (실제 카테고리 id는 1부터라 겹치지 않음)
  // - 저축 거래: 저축 봉투(기본) / 투자 거래: 투자 봉투(기본) / 지출: 봉투에서 꺼내 쓰기
  static const int fromSaving = -1; // 저축 봉투
  static const int fromInvest = -2; // 투자 봉투

  // 기본값 지정 및 선택된 값 저장 변수
  String selectedTransactionType = '지출';
  String selectedTransactionCategory = ''; // 카테고리 목록을 불러온 뒤 첫 번째로 채움
  DateTime selectedDate = DateTime.now();

  int? selectedBudgetCategoryId; // 선택된 예산 카테고리 ID (선택 전에는 null)

  @override
  void initState() {
    super.initState();
    _loadBudgetCategories();
    _loadHome();
    _loadEntryCategories();
    // 유형 선택 화면에서 넘어온 경우 (카테고리 기본값은 목록을 불러온 뒤 첫 번째로)
    if (widget.type != null) {
      selectedTransactionType = widget.type!;
    }

    if (widget.date != null) {
      selectedDate = widget.date!;
    }

    // 새 저축·투자 거래는 그 봉투에서 가져오는 것이 기본
    if (widget.transaction == null) {
      if (selectedTransactionType == '저축') selectedBudgetCategoryId = fromSaving;
      if (selectedTransactionType == '투자') selectedBudgetCategoryId = fromInvest;
    }

    // 수정 모드면 기존 값 채우기
    if (widget.transaction != null) {
      transactionName.text = widget.transaction!.title;
      transactionPrice.text = formatNumber(widget.transaction!.amount); // 쉼표가 들어간 모양으로
      selectedTransactionType = widget.transaction!.type;
      selectedTransactionCategory = widget.transaction!.category;
      selectedBudgetCategoryId = widget.transaction!.budgetCategoryId; // 변경
      // 봉투에서 가져온 거래면 드롭다운의 특별한 값으로
      if (widget.transaction!.fundSource == '저축') selectedBudgetCategoryId = fromSaving;
      if (widget.transaction!.fundSource == '투자') selectedBudgetCategoryId = fromInvest;
      selectedDate = widget.transaction!.date;
      transactionMemo.text = widget.transaction!.memo ?? ''; // null일 때 기본값
    }
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _memoFocus.dispose();
    super.dispose();
  }

  // 이 거래가 반영될 달의 홈 요약 (봉투·카테고리 남은 돈 표시용, 실패해도 조용히 넘어감)
  HomeModel? _home;

  // 예산 반영 달: 고른 날짜의 달과 입력한 달(새 거래면 지금) 중 이른 달
  // → 미래 날짜로 미리 넣는 지출은 지금 달 예산에서 빠지므로, 남은 돈도 지금 달 것을 보여 줌
  DateTime get _budgetMonth {
    final created = widget.transaction?.createdAt ?? DateTime.now();
    final byDate = DateTime(selectedDate.year, selectedDate.month);
    final byCreated = DateTime(created.year, created.month);
    return byCreated.isBefore(byDate) ? byCreated : byDate;
  }

  Future<void> _loadHome() async {
    try {
      final month = _budgetMonth;
      final home = await AppRepositories.home.getHome(month.year, month.month);
      if (mounted) setState(() => _home = home);
    } catch (_) {
      if (mounted) setState(() => _home = null);
    }
  }

  // 금액 칸 아래: "12월 저축 봉투 남은 돈 120,000원" / "12월 생활비 남은 돈 …" (수입·못 읽었으면 null)
  String? get _remainingHelp {
    final home = _home;
    final source = selectedBudgetCategoryId;
    if (home == null || selectedTransactionType == '수입' || source == null) return null;
    final String name;
    final int remaining;
    if (source == fromSaving) {
      name = '저축 봉투';
      remaining = home.savingEnvelope.remaining;
    } else if (source == fromInvest) {
      name = '투자 봉투';
      remaining = home.investEnvelope.remaining;
    } else {
      final matches = home.categories.where((c) => c.categoryId == source);
      if (matches.isEmpty) return null;
      name = matches.first.name;
      remaining = matches.first.remaining;
    }
    return '${_budgetMonth.month}월 $name 남은 돈 ${formatWon(remaining)}';
  }

  // 날짜 선택 함수 (2026년 1월부터 2년 뒤 연말까지)
  Future<void> _selectDate(BuildContext context) async {
    final picked = await showDatePickDialog(
      context,
      initialDate: selectedDate,
      firstDate: DateTime(2026),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
    );

    if (picked != null) {
      setState(() {
        selectedDate = picked;
      });
      _loadHome(); // 달이 바뀌면 남은 돈도 그 달 것으로
    }
  }

  Future<void> _loadBudgetCategories() async {
    final List<BudgetCategoryModel> cats;
    try {
      cats = await _budgetCategoryService.getCategories();
    } catch (e) {
      // 읽기 실패: 예산 카테고리 드롭다운만 비어 있게 두고 알림
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '예산 카테고리를 불러오지 못했어요.'))));
      return;
    }
    if (!mounted) return;
    setState(() {
      budgetCategories = cats;
      // 수정 모드에서는 initState에서 기존 출처를 넣어 둠 → 비어 있을 때만 첫 번째로 채움
      if (cats.isNotEmpty && selectedBudgetCategoryId == null) {
        selectedBudgetCategoryId = cats.first.id;
      }
    });
  }

  // 수입·지출 카테고리 목록 불러오기
  Future<void> _loadEntryCategories() async {
    try {
      final income = await AppRepositories.entryCategories.getCategories('수입');
      final expense = await AppRepositories.entryCategories.getCategories('지출');
      if (!mounted) return;
      setState(() {
        incomeCategories = income.map((c) => c.name).toList();
        expenseCategories = expense.map((c) => c.name).toList();
        entryCategoriesLoaded = true;
        // 새 거래면 그 유형의 첫 번째 카테고리를 기본값으로
        if (selectedTransactionCategory.isEmpty) {
          final list = selectedTransactionType == '수입'
              ? incomeCategories
              : expenseCategories;
          if (list.isNotEmpty) selectedTransactionCategory = list.first;
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '카테고리를 불러오지 못했어요.'))));
    }
  }

  // 예산 카테고리 드롭다운 항목
  // 수정하는 거래의 출처가 이미 삭제된 카테고리면 목록에 없음 → Dropdown은 value가 items에 없으면 크래시하므로
  // 거래에 저장된 이름으로 항목을 하나 더 만들어 줌 (출처를 안 바꾸면 삭제된 카테고리도 유지)
  // envelopes: 맨 앞에 넣을 봉투 항목 (저축 거래 = 저축 봉투, 투자 거래 = 투자 봉투, 지출 = 둘 다 "꺼내 쓰기")
  List<DropdownMenuItem<int>> _budgetCategoryItems() {
    DropdownMenuItem<int> envelopeItem(int value, String label) => DropdownMenuItem<int>(
      value: value,
      child: Text(label, style: TextStyle(fontSize: 14)),
    );
    final items = <DropdownMenuItem<int>>[
      if (selectedTransactionType == '저축') envelopeItem(fromSaving, '저축 봉투'),
      if (selectedTransactionType == '투자') envelopeItem(fromInvest, '투자 봉투'),
    ];
    items.addAll(
      budgetCategories.where((c) => c.name != '저축').map<DropdownMenuItem<int>>((c) {
        return DropdownMenuItem<int>(
          value: c.id,
          child: Text(c.name, style: TextStyle(fontSize: 14)),
        );
      }),
    );

    final old = widget.transaction;
    final exists = budgetCategories.any((c) => c.id == selectedBudgetCategoryId);
    if (old != null &&
        old.budgetCategoryId != null &&
        old.budgetCategoryId == selectedBudgetCategoryId &&
        !exists) {
      items.add(
        DropdownMenuItem<int>(
          value: old.budgetCategoryId,
          child: Text('${old.budgetCategoryName} (삭제됨)', style: TextStyle(fontSize: 14)),
        ),
      );
    }
    // 지출: 봉투에서 꺼내 쓰기 (예산 카테고리는 줄지 않고 그 봉투에서 빠짐, 지출 합계에는 들어감)
    // 적금·파킹통장 등 자산에서 꺼내 쓰는 건 자산 탭 → 자산 → 출금
    if (selectedTransactionType == '지출') {
      items.add(envelopeItem(fromSaving, '저축 봉투에서 꺼내 쓰기'));
      items.add(envelopeItem(fromInvest, '투자 봉투에서 꺼내 쓰기'));
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 공간이 넉넉하면 지금처럼 위아래로 퍼지고, 키보드가 올라와 모자라면 스크롤
      // (LayoutBuilder로 화면 높이를 알아낸 뒤 최소 높이를 화면 높이로 → spaceAround가 그대로 동작)
      body: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          keyboardDismissBehavior:
              ScrollViewKeyboardDismissBehavior.onDrag, // 스크롤하면 키보드 내림
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.all(40.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 24.0),
                      child: Text(
                        widget.transaction != null ? '거래 수정' : (widget.type ?? '거래 추가'),
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                      ),
                    ),
                    Column(
                      children: [
                        TextField(
                          controller: transactionPrice,
                          // 아래에 고른 출처(봉투·카테고리)에 그 달 남은 돈
                          decoration: inputDecoration(
                            '금액',
                          ).copyWith(helperText: _remainingHelp),
                          keyboardType: TextInputType.number,
                          inputFormatters: [ThousandsFormatter()], // 입력하는 동안 세 자리마다 쉼표
                          autofocus: widget.transaction != null ? false : true,
                          textInputAction: TextInputAction.next,
                          onSubmitted: (_) =>
                              FocusScope.of(context).requestFocus(_nameFocus),
                          readOnly: // 수입은 금액 수정 불가
                              widget.transaction != null &&
                              widget.transaction!.type == '수입',
                        ),
                        SizedBox(height: 20),
                        TextField(
                          controller: transactionName,
                          decoration: inputDecoration(
                            '거래명 (20자)',
                          ).copyWith(counterText: ''), // 글자 수 세는 숫자는 숨김 (제목에 제한 표시)
                          maxLength: 20, // 20자 넘게는 입력 안 됨
                          focusNode: _nameFocus,
                          keyboardType: TextInputType.text,
                          textInputAction: TextInputAction.next,
                          onSubmitted: (_) =>
                              FocusScope.of(context).requestFocus(_memoFocus),
                        ),
                        SizedBox(height: 20),

                        if (widget.transaction != null) ...[
                          DropdownButtonFormField<String>(
                            // 드롭다운을 열기 전에 키보드를 내림 (안 그러면 고른 뒤 이전 입력칸으로 커서가 돌아감)
                            onTap: () => FocusScope.of(context).unfocus(),
                            decoration: inputDecoration('유형'),
                            initialValue: selectedTransactionType,
                            dropdownColor: Colors.white, // 목록 배경색
                            borderRadius: BorderRadius.circular(12), // 목록 모서리
                            items: transactionTypes.map<DropdownMenuItem<String>>((
                              String value,
                            ) {
                              return DropdownMenuItem<String>(
                                value: value,
                                child: Text(value),
                              );
                            }).toList(),
                            // 유형은 바꿀 수 없음 → null이면 비활성화: 값은 보이지만 바꿀 수 없음
                            onChanged: null,
                          ),
                          SizedBox(height: 20),
                        ],

                        // 카테고리 드롭다운 (수입·지출만. 저축·투자는 유형 이름으로 채움)
                        if (entryCategoriesLoaded &&
                            (selectedTransactionType == '수입' ||
                                selectedTransactionType == '지출')) ...[
                          DropdownButtonFormField<String>(
                            // 드롭다운을 열기 전에 키보드를 내림 (안 그러면 고른 뒤 이전 입력칸으로 커서가 돌아감)
                            onTap: () => FocusScope.of(context).unfocus(),
                            // initialValue는 처음 한 번만 쓰이므로, 값이 바뀌면 key로 새로 그림
                            key: ValueKey('entry-$selectedTransactionCategory'),
                            decoration: inputDecoration('카테고리'),
                            initialValue: selectedTransactionCategory,
                            dropdownColor: Colors.white, // 목록 배경색
                            borderRadius: BorderRadius.circular(12), // 목록 모서리
                            items: currentCategoryList.map<DropdownMenuItem<String>>((
                              String value,
                            ) {
                              return DropdownMenuItem<String>(
                                value: value,
                                child: Text(value, style: TextStyle(fontSize: 14)),
                              );
                            }).toList(),
                            onChanged: (String? newValue) {
                              setState(() {
                                selectedTransactionCategory = newValue!;
                              });
                            },
                          ),
                          SizedBox(height: 20),
                        ],

                        // 저축·투자일 때 가져올 곳: 그 봉투(기본) 또는 예산 카테고리
                        if (selectedTransactionType == '저축' ||
                            selectedTransactionType == '투자') ...[
                          DropdownButtonFormField<int>(
                            // 드롭다운을 열기 전에 키보드를 내림 (안 그러면 고른 뒤 이전 입력칸으로 커서가 돌아감)
                            onTap: () => FocusScope.of(context).unfocus(),
                            key: ValueKey(
                              'source-$selectedBudgetCategoryId-${budgetCategories.length}',
                            ),
                            decoration: inputDecoration('예산 출처'),
                            initialValue: selectedBudgetCategoryId,
                            dropdownColor: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            items: _budgetCategoryItems(),
                            onChanged: (int? newValue) {
                              setState(() {
                                selectedBudgetCategoryId = newValue;
                              });
                            },
                          ),
                          SizedBox(height: 20),
                        ],

                        // 예산 카테고리 드롭다운 (지출일 때만 표시)
                        if (selectedTransactionType == '지출') ...[
                          DropdownButtonFormField<int>(
                            // 드롭다운을 열기 전에 키보드를 내림 (안 그러면 고른 뒤 이전 입력칸으로 커서가 돌아감)
                            onTap: () => FocusScope.of(context).unfocus(),
                            key: ValueKey(
                              'budget-$selectedBudgetCategoryId-${budgetCategories.length}',
                            ),
                            decoration: inputDecoration('예산 카테고리'),
                            initialValue: selectedBudgetCategoryId,
                            dropdownColor: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            items: _budgetCategoryItems(),
                            onChanged: (int? newValue) {
                              setState(() {
                                selectedBudgetCategoryId = newValue;
                              });
                            },
                          ),
                          SizedBox(height: 20),
                        ],

                        // 날짜 선택
                        GestureDetector(
                          onTap: () {
                            FocusScope.of(
                              context,
                            ).unfocus(); // 달력을 닫은 뒤 입력칸으로 커서가 돌아가지 않게
                            _selectDate(context);
                          },
                          child: InputDecorator(
                            decoration: inputDecoration('날짜'),
                            child: Text(
                              formatDate(selectedDate),
                              style: TextStyle(fontSize: 14),
                            ),
                          ),
                        ),
                        SizedBox(height: 20),

                        // 메모
                        TextField(
                          controller: transactionMemo,
                          decoration: inputDecoration(
                            '메모 (255자)',
                          ).copyWith(counterText: ''),
                          maxLength: 255,
                          keyboardType: TextInputType.multiline,
                          focusNode: _memoFocus,
                          maxLines: 3,
                          textInputAction: TextInputAction.done,
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        // 저장 버튼
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: isLoading
                                ? null
                                : () async {
                                    setState(() => isLoading = true);
                                    try {
                                      final isSavingOrInvest =
                                          selectedTransactionType == '저축' ||
                                          selectedTransactionType == '투자';
                                      final transaction = TransactionModel(
                                        // ?: null 허용, ??: null일 때 기본값
                                        id:
                                            widget.transaction?.id ??
                                            0, // 수정 모드면 기존 id, 추가 모드면 0
                                        title: transactionName.text,
                                        amount: int.parse(
                                          transactionPrice.text.replaceAll(',', ''),
                                        ), // 쉼표를 빼고 숫자로
                                        type: selectedTransactionType,
                                        // 저축·투자는 카테고리 대신 유형 이름
                                        category: isSavingOrInvest
                                            ? selectedTransactionType
                                            : selectedTransactionCategory,
                                        // 수입은 출처 없음. 지출·저축·투자는 화면에서 고른 출처
                                        // (특별한 값 -1/-2 = 저축·투자에서 꺼내 쓰기 → 카테고리 id 대신 fundSource)
                                        budgetCategoryId:
                                            selectedTransactionType == '수입' ||
                                                (selectedBudgetCategoryId ?? 0) < 0
                                            ? null
                                            : selectedBudgetCategoryId,
                                        // 봉투를 골랐으면 fundSource ('자산'은 자산 탭에서만 만들고, 수정할 때 그대로 유지)
                                        fundSource: selectedTransactionType == '수입'
                                            ? null
                                            : widget.transaction?.fundSource == '자산'
                                            ? '자산'
                                            : selectedBudgetCategoryId == fromSaving
                                            ? '저축'
                                            : selectedBudgetCategoryId == fromInvest
                                            ? '투자'
                                            : null,
                                        date: selectedDate,
                                        memo: transactionMemo.text,
                                      );

                                      // 저장소에 저장 (추가 or 수정)
                                      // 수입이면 자동 저축·투자는 저장소가 만듦 → 화면은 거래 하나만 보냄
                                      if (widget.transaction == null) {
                                        await _transactionService.addTransaction(
                                          transaction,
                                        );
                                      } else {
                                        await _transactionService.updateTransaction(
                                          transaction,
                                        );
                                      }
                                      if (!context.mounted) return;
                                      // 수정: 상세 화면으로 돌아가며 저장했다고 알림(true) → 상세도 닫히고 목록 새로고침
                                      // 추가: 유형 선택 화면까지 한 번에 닫고 처음 화면으로
                                      if (widget.transaction != null) {
                                        Navigator.pop(context, true);
                                      } else {
                                        Navigator.popUntil(
                                          context,
                                          (route) => route.isFirst,
                                        );
                                      }
                                    } on FormatException {
                                      // 금액 칸이 비었거나 숫자가 아님 (int.parse 실패)
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('금액을 숫자로 입력해주세요.')),
                                      );
                                      setState(() => isLoading = false);
                                    } catch (e) {
                                      // 규칙 위반(금액·거래명·출처 등)
                                      if (!context.mounted) return;
                                      final message = errorMessage(e, '저장에 실패했어요.');
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(SnackBar(content: Text(message)));
                                      setState(() => isLoading = false);
                                    }
                                  },
                            child: isLoading
                                ? SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text('저장'),
                          ),
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () {
                              // 수정이면 상세 화면으로, 추가면 처음 화면으로
                              if (widget.transaction != null) {
                                Navigator.pop(context);
                              } else {
                                Navigator.popUntil(context, (route) => route.isFirst);
                              }
                            },
                            child: Text('돌아가기'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
