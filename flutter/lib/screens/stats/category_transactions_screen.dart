// [역할] 통계 → 카테고리별 지출에서 카테고리를 누르면 열리는 화면
// - 그 달의 그 카테고리 지출 내역 (최근 날짜 순) + 합계
// - 통계와 같은 기준: 거래 날짜가 그 달이고 유형이 지출, 카테고리 이름이 같은 거래
// - 내역을 누르면 거래 상세. 돌아오면 다시 읽음 (상세에서 고치거나 지웠을 수 있으므로)

import 'package:flutter/material.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/transaction_model.dart';
import 'package:moa/screens/transaction/transaction_detail_screen.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/utils/format.dart';

class CategoryTransactionsScreen extends StatefulWidget {
  final DateTime month; // 보고 있던 달 (그 달 1일)
  final String category; // 지출 카테고리 이름 (식비, 교통 ...)
  final Color color; // 통계 원형 그래프에서 이 카테고리 색

  const CategoryTransactionsScreen({
    super.key,
    required this.month,
    required this.category,
    required this.color,
  });

  @override
  State<CategoryTransactionsScreen> createState() => _CategoryTransactionsScreenState();
}

class _CategoryTransactionsScreenState extends State<CategoryTransactionsScreen> {
  List<TransactionModel> _items = [];
  bool _loading = true;

  int get _total => _items.fold(0, (sum, t) => sum + t.amount);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await AppRepositories.transactions.getMonthlyTransactions(
        widget.month.year,
        widget.month.month,
      );
      if (!mounted) return;
      setState(() {
        // 저장소가 이미 최근 날짜 순으로 줌
        _items = all
            .where((t) => t.type == '지출' && t.category == widget.category)
            .toList();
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
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.month.month}월 ${widget.category}',
          style: TextStyle(fontSize: 17),
        ),
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
              children: [
                // 합계 카드
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: widget.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        '${_items.length}건',
                        style: TextStyle(fontSize: 13, color: Colors.grey[700]),
                      ),
                      Spacer(),
                      Text(
                        formatWon(_total),
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 12),
                if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Center(
                      child: Text('내역이 없어요.', style: TextStyle(color: Colors.grey[500])),
                    ),
                  ),
                for (final t in _items) _buildItem(t),
              ],
            ),
    );
  }

  // 내역 한 줄: 날짜 · 거래명 (+ 출처) · 금액
  Widget _buildItem(TransactionModel t) {
    final source = t.sourceLabel;
    return InkWell(
      onTap: () => _openDetail(t),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                '${t.date.month}.${t.date.day.toString().padLeft(2, '0')}',
                style: TextStyle(fontSize: 13, color: Colors.grey[600]),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  if (source != null)
                    Text(source, style: TextStyle(fontSize: 11, color: Colors.grey[500])),
                ],
              ),
            ),
            Text(
              '-${formatWon(t.amount)}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Colors.red,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
