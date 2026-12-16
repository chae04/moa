// [역할] 예산 봉투 내역 (홈의 예산 봉투 카드를 누르면)
// - 봉투 = 예산 카테고리(생활비 등) 또는 저축·투자 봉투
// - 위: 남은 돈 + 구성 (이번 달 예산, 지난달에서 넘어온 돈, 자산에서 채운 돈, 쓴 돈)
// - 아래: 그 달 이 봉투에서 나간 거래와 채운 돈 (날짜 최신순)
//   - 기준은 예산 반영 달: 미래 날짜로 미리 넣은 지출도 입력한 달 봉투에 보임
// - 거래를 누르면 거래 상세. 돌아오면 숫자와 내역을 다시 읽음

import 'package:flutter/material.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/home_model.dart';
import 'package:moa/models/transaction_model.dart';
import 'package:moa/screens/transaction/transaction_detail_screen.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/utils/format.dart';

class EnvelopeDetailScreen extends StatefulWidget {
  final DateTime month; // 홈에서 보고 있던 달
  final String name; // 화면 제목: 카테고리 이름 또는 "저축 봉투"
  final int? categoryId; // 예산 카테고리 봉투면 그 id
  final String? envelope; // 저축·투자 봉투면 '저축' / '투자'

  const EnvelopeDetailScreen({
    super.key,
    required this.month,
    required this.name,
    this.categoryId,
    this.envelope,
  });

  @override
  State<EnvelopeDetailScreen> createState() => _EnvelopeDetailScreenState();
}

// 목록 한 줄: 거래 또는 채운 돈
typedef _Line = ({DateTime date, TransactionModel? transaction, EnvelopeFill? fill});

class _EnvelopeDetailScreenState extends State<EnvelopeDetailScreen> {
  // 숫자 (홈과 같은 값): 이번 달 예산, 넘어온 돈, 채운 돈, 쓴 돈, 남은 돈
  ({int budget, int carryover, int filled, int used, int remaining})? _numbers;
  List<_Line> _lines = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final y = widget.month.year, m = widget.month.month;
    try {
      final home = await AppRepositories.home.getHome(y, m);
      final detail = await AppRepositories.home.getEnvelopeDetail(
        y,
        m,
        categoryId: widget.categoryId,
        envelope: widget.envelope,
      );
      if (!mounted) return;

      // 홈 요약에서 이 봉투의 숫자 찾기
      ({int budget, int carryover, int filled, int used, int remaining})? numbers;
      if (widget.categoryId != null) {
        final found = home.categories.where((c) => c.categoryId == widget.categoryId);
        if (found.isNotEmpty) {
          final c = found.first;
          numbers = (
            budget: c.budget,
            carryover: c.carryover,
            filled: c.filled,
            used: c.used,
            remaining: c.remaining,
          );
        }
      } else {
        final e = widget.envelope == '투자' ? home.investEnvelope : home.savingEnvelope;
        numbers = (
          budget: e.budget,
          carryover: e.carryover,
          filled: e.filled,
          used: e.used,
          remaining: e.remaining,
        );
      }

      // 거래와 채운 돈을 한 목록으로 (날짜 최신순)
      final lines = <_Line>[
        for (final t in detail.transactions) (date: t.date, transaction: t, fill: null),
        for (final f in detail.fills) (date: f.date, transaction: null, fill: f),
      ]..sort((a, b) => b.date.compareTo(a.date));

      setState(() {
        _numbers = numbers;
        _lines = lines;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '내역을 불러오지 못했어요.'))));
    }
  }

  Future<void> _openDetail(TransactionModel t) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => TransactionDetailScreen(transaction: t)),
    );
    _load(); // 상세에서 고치거나 지웠을 수 있으므로
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.month.month}월 ${widget.name}',
          style: TextStyle(fontSize: 17),
        ),
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
              children: [
                if (_numbers != null) _buildSummary(_numbers!),
                SizedBox(height: 16),
                if (_lines.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: Center(
                      child: Text(
                        '이 달에 이 봉투에서 쓴 돈이 없어요.',
                        style: TextStyle(color: Colors.grey[500]),
                      ),
                    ),
                  ),
                for (final line in _lines)
                  line.transaction != null
                      ? _buildTransaction(line.transaction!)
                      : _buildFill(line.fill!),
              ],
            ),
    );
  }

  // 위쪽 카드: 남은 돈 크게 + 구성
  Widget _buildSummary(
    ({int budget, int carryover, int filled, int used, int remaining}) n,
  ) {
    final over = n.remaining < 0;
    Widget row(String label, String value, {Color? color}) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: Colors.grey[700])),
          Spacer(),
          Text(value, style: TextStyle(fontSize: 13, color: color)),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: primaryColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('남은 돈', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
          SizedBox(height: 4),
          Text(
            formatWon(n.remaining),
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: over ? Colors.red : primaryColor,
            ),
          ),
          SizedBox(height: 8),
          row('이번 달 예산', formatWon(n.budget)),
          if (n.carryover != 0) row('지난달에서 넘어온 돈', formatSignedWon(n.carryover)),
          if (n.filled != 0) row('자산에서 채운 돈', formatSignedWon(n.filled)),
          row('쓴 돈', '-${formatWon(n.used)}', color: Colors.red),
        ],
      ),
    );
  }

  // 거래 한 줄: 날짜 · 거래명 (카테고리·유형) · -금액
  Widget _buildTransaction(TransactionModel t) {
    // 지출이면 지출 카테고리, 저축·투자면 유형, 자산으로 들어갔으면 "→ 자산"
    final sub = [
      t.type == '지출' ? t.category : t.type,
      if (t.assetName != null && t.type != '지출') '→ ${t.assetName}',
      if (t.budgetMonthIfDifferent != null) '미리 입력',
    ].join(' · ');
    return InkWell(
      onTap: () => _openDetail(t),
      borderRadius: BorderRadius.circular(8),
      child: _line(
        date: t.date,
        title: t.title,
        sub: sub,
        amount: '-${formatWon(t.amount)}',
        color: t.type == '지출' ? Colors.red : Colors.green[700]!,
      ),
    );
  }

  // 채운 돈 한 줄: 날짜 · 예산 채우기 (자산 이름) · +금액
  Widget _buildFill(EnvelopeFill f) => _line(
    date: f.date,
    title: '예산 채우기',
    sub: [f.assetName, if (f.memo != null) f.memo!].join(' · '),
    amount: '+${formatWon(f.amount)}',
    color: Colors.blue,
  );

  Widget _line({
    required DateTime date,
    required String title,
    required String sub,
    required String amount,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(
              '${date.month}.${date.day.toString().padLeft(2, '0')}',
              style: TextStyle(fontSize: 13, color: Colors.grey[600]),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                if (sub.isNotEmpty)
                  Text(sub, style: TextStyle(fontSize: 11, color: Colors.grey[500])),
              ],
            ),
          ),
          Text(
            amount,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }
}
