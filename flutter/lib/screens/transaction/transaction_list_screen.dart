import 'package:flutter/material.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/models/transaction_model.dart';
import 'package:moa/screens/transaction/transaction_type_screen.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/data/repositories.dart';
import 'package:moa/screens/transaction/transaction_detail_screen.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/widgets/month_calendar.dart';

class TransactionListScreen extends StatefulWidget {
  final int? year;
  final int? month;
  final DateTime? selectedDate;
  final Function(int year, int month)? onChanged;
  const TransactionListScreen({
    super.key,
    this.year,
    this.month,
    this.selectedDate,
    this.onChanged,
  });

  @override
  State<TransactionListScreen> createState() => _TransactionListScreenState();
}

class _TransactionListScreenState extends State<TransactionListScreen> {
  final TransactionRepository _transactionService = AppRepositories.transactions;
  List<TransactionModel> transactions = []; // 선택한 날의 거래
  List<TransactionModel> _monthTransactions = []; // 그 달 전체 거래 (달력의 날짜별 지출 계산용)
  bool _showCalendar = true; // 처음엔 달력. 제목 옆 달력 버튼으로 접으면 앞뒤 3일 날짜 줄
  bool isLoading = true;
  int selectedYear = DateTime.now().year;
  int selectedMonth = DateTime.now().month;
  late DateTime _selectedDate;

  // 앞뒤 3일 날짜 리스트 생성
  List<DateTime> get _dateSlider => List.generate(7, (i) {
    return _selectedDate.add(Duration(days: i - 3));
  });

  @override
  void initState() {
    super.initState();
    selectedYear = widget.year ?? DateTime.now().year;
    selectedMonth = widget.month ?? DateTime.now().month;
    _selectedDate = widget.selectedDate ?? DateTime.now();

    _loadTransactions();
  }

  @override
  void didUpdateWidget(TransactionListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.year != widget.year || oldWidget.month != widget.month) {
      selectedYear = widget.year ?? DateTime.now().year;
      selectedMonth = widget.month ?? DateTime.now().month;
      _loadTransactions();
    }
  }

  Future<void> _loadTransactions() async {
    final List<TransactionModel> result;
    try {
      result = await _transactionService.getMonthlyTransactions(
        selectedYear,
        selectedMonth,
      );
    } catch (e) {
      // 읽기 실패: 목록은 이전 값 유지, 로딩만 끄고 알림
      if (!mounted) return;
      setState(() => isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '거래 목록을 불러오지 못했어요.'))));
      return;
    }

    if (!mounted) return;
    setState(() {
      _monthTransactions = result;
      // 선택된 날짜의 거래만 필터링
      transactions = result
          .where(
            (t) =>
                t.date.year == _selectedDate.year &&
                t.date.month == _selectedDate.month &&
                t.date.day == _selectedDate.day,
          )
          .toList();
      isLoading = false;
    });
  }

  // 달력에 표시할 날짜별 지출 합계 (그날 0시 → 금액)
  Map<DateTime, int> get _dailyExpense {
    final map = <DateTime, int>{};
    for (final t in _monthTransactions.where((t) => t.type == '지출')) {
      final day = DateTime(t.date.year, t.date.month, t.date.day);
      map[day] = (map[day] ?? 0) + t.amount;
    }
    return map;
  }

  // 날짜 선택 (달력·날짜 줄 공통): 같은 달이면 이미 읽은 거래에서 다시 거르고, 다른 달이면 새로 읽음
  void _selectDate(DateTime date) {
    final sameMonth = date.year == selectedYear && date.month == selectedMonth;
    setState(() {
      _selectedDate = date;
      selectedYear = date.year;
      selectedMonth = date.month;
    });
    if (sameMonth) {
      setState(() {
        transactions = _monthTransactions
            .where(
              (t) =>
                  t.date.year == date.year &&
                  t.date.month == date.month &&
                  t.date.day == date.day,
            )
            .toList();
      });
    } else {
      _loadTransactions();
    }
  }

  // 한 달 달력 (예전 홈 화면의 캘린더)
  Widget _buildCalendar() {
    return MonthCalendar(
      focusedDay: _selectedDate,
      selectedDay: _selectedDate,
      dailyExpense: _dailyExpense,
      onDaySelected: _selectDate,
      // 달을 넘기면 그 달 1일을 선택하고 그 달 거래를 읽음 (이번 달로 돌아오면 오늘)
      onPageChanged: (focused) {
        final now = DateTime.now();
        final isThisMonth = focused.year == now.year && focused.month == now.month;
        _selectDate(
          isThisMonth
              ? DateTime(now.year, now.month, now.day)
              : DateTime(focused.year, focused.month, 1),
        );
      },
    );
  }

  // 상단 날짜 위젯
  Widget _buildDateSlider() {
    return AnimatedSwitcher(
      duration: Duration(milliseconds: 300),
      // transitionBuilder: (child, animation) {
      //   return SlideTransition(
      //     position: Tween<Offset>(
      //       begin: Offset(1.0, 0.0),
      //       end: Offset.zero,
      //     ).animate(animation),
      //     child: child,
      //   );
      // },
      child: SizedBox(
        key: ValueKey(_selectedDate), // 날짜 바뀌면 애니메이션 트리거
        height: 60,
        child: Row(
          children: List.generate(7, (index) {
            final date = _dateSlider[index];
            final isSelected =
                date.day == _selectedDate.day &&
                date.month == _selectedDate.month &&
                date.year == _selectedDate.year;

            return Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 3),
                child: AnimatedContainer(
                  duration: Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    color: isSelected ? primaryColor : Colors.grey[100],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _selectedDate = date;
                          selectedYear = date.year;
                          selectedMonth = date.month;
                        });
                        _loadTransactions();
                      },
                      borderRadius: BorderRadius.circular(12),
                      splashColor: primaryColor.withValues(alpha: 0.3),
                      highlightColor: primaryColor.withValues(alpha: 0.1),
                      child: SizedBox(
                        height: 60,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AnimatedDefaultTextStyle(
                              duration: Duration(milliseconds: 200),
                              style: TextStyle(
                                fontSize: 11,
                                color: isSelected ? Colors.white : Colors.grey[600]!,
                              ),
                              child: Text('${date.month}/${date.day}'),
                            ),
                            AnimatedDefaultTextStyle(
                              duration: Duration(milliseconds: 200),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : Colors.grey[800]!,
                              ),
                              child: Text(
                                ['일', '월', '화', '수', '목', '금', '토'][date.weekday % 7],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.only(left: 24.0, top: 60.0, right: 24.0, bottom: 24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            // 제목 + 달력 펼치기 버튼
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '거래 목록',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  onPressed: () => setState(() => _showCalendar = !_showCalendar),
                  icon: Icon(
                    _showCalendar ? Icons.calendar_month : Icons.calendar_month_outlined,
                    color: primaryColor,
                  ),
                  tooltip: _showCalendar ? '달력 접기' : '달력 펼치기',
                ),
              ],
            ),

            // 지금 보고 있는 달 (고른 날짜 기준. 달력을 넘기거나 날짜를 바꾸면 같이 바뀜)
            Text(
              '${_selectedDate.year}년 ${_selectedDate.month}월',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Colors.grey[700],
              ),
            ),
            SizedBox(height: 12),

            // 달력을 펼치면 한 달 달력, 접으면 앞뒤 3일 날짜 줄
            _showCalendar ? _buildCalendar() : _buildDateSlider(),

            // 로딩 중이면 스피너, 아니면 목록 표시
            isLoading
                ? CircularProgressIndicator()
                : transactions.isEmpty
                // 빈 날: 안내 문구 (아무것도 없는 흰 화면보다 다음 행동을 알려 줌)
                ? Expanded(
                    child: Center(
                      child: Text(
                        '이 날은 거래가 없어요.\n아래 추가 버튼으로 기록해 보세요.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey[500], fontSize: 13),
                      ),
                    ),
                  )
                : Expanded(
                    child: ListView.builder(
                      itemCount: transactions.length,
                      // ListView.builder itemBuilder 부분만 교체
                      itemBuilder: (context, index) {
                        final transaction = transactions[index];
                        final isIncome = transaction.type == '수입';
                        final isSaving = transaction.type == '저축';
                        final isInvest = transaction.type == '투자';
                        final amountColor = isIncome
                            ? Colors.blue
                            : isSaving || isInvest
                            ? Colors.green
                            : Colors.red;
                        // 수입 +, 지출 -, 저축·투자는 내 돈이 늘거나 준 게 아니라 옮긴 것이라 부호 없음
                        final amountPrefix = isIncome
                            ? '+'
                            : isSaving || isInvest
                            ? ''
                            : '-';

                        return Container(
                          margin: EdgeInsets.only(bottom: 8),
                          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            color: Colors.grey[50],
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: InkWell(
                            // 누르면 거래 상세 (수정·삭제는 상세 화면의 버튼으로). 돌아오면 목록 다시 읽기
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    TransactionDetailScreen(transaction: transaction),
                              ),
                            ).then((_) => _loadTransactions()),
                            child: Row(
                              children: [
                                // 왼쪽 : 거래명, 카테고리
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            transaction.title,
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                            ),
                                          ),
                                          SizedBox(width: 10),
                                          Text(
                                            // 봉투·자산에서 가져왔으면 출처도 같이 (예: 식비 · 저축 봉투에서)
                                            transaction.fundSource != null
                                                ? '${transaction.category} · ${transaction.sourceLabel}'
                                                : transaction.category,
                                            style: TextStyle(
                                              color: Colors.grey,
                                              fontSize: 12,
                                            ),
                                          ),
                                          // 수입 입력 시 만들어진 자동 저축·투자 표시
                                          if (transaction.isAuto) ...[
                                            SizedBox(width: 6),
                                            Container(
                                              padding: EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.green.withValues(
                                                  alpha: 0.1,
                                                ),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '자동',
                                                style: TextStyle(
                                                  color: Colors.green,
                                                  fontSize: 10,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                // 오른쪽 : 금액
                                Text(
                                  '$amountPrefix${transaction.amount.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},')}원',
                                  style: TextStyle(
                                    color: amountColor,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => TransactionTypeScreen(date: _selectedDate),
                      ),
                    ).then((_) => _loadTransactions());
                  },
                  icon: Icon(Icons.add, size: 16),
                  label: Text('추가'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
