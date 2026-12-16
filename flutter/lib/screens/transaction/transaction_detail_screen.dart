// [역할] 거래 상세 (거래 목록·통계 카테고리 내역에서 거래를 누르면)
// - 아래 버튼: [수정] [삭제] → 목록 보기
//   - 수정: 거래 폼으로. 저장하면 이 화면도 닫혀서 목록이 새 값으로 다시 읽힘
//   - 삭제: 한 번 더 물어본 뒤 지우고 이 화면 닫기
//   - 자동 거래·자산 입출금 거래는 여기서 수정할 수 없어서 수정 버튼 대신 안내 (삭제는 가능)

import 'package:intl/intl.dart';
import 'package:flutter/material.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/transaction_model.dart';
import 'package:moa/screens/transaction/transaction_form_screen.dart';
import 'package:moa/utils/error_message.dart';

class TransactionDetailScreen extends StatefulWidget {
  final TransactionModel transaction;
  const TransactionDetailScreen({super.key, required this.transaction});

  @override
  State<TransactionDetailScreen> createState() => _TransactionDetailScreenState();
}

class _TransactionDetailScreenState extends State<TransactionDetailScreen> {
  // 변수 선언
  late String transactionName;
  late int transactionPrice;
  late String transactionType;
  late String transactionCategory;
  late int? budgetCategoryId;
  late String date;
  late String memo;

  @override
  void initState() {
    super.initState();
    transactionName = widget.transaction.title;
    transactionPrice = widget.transaction.amount;
    transactionType = widget.transaction.type;
    transactionCategory = widget.transaction.category;
    budgetCategoryId = widget.transaction.budgetCategoryId;
    date = DateFormat('yyyy.MM.dd').format(widget.transaction.date);
    memo = widget.transaction.memo ?? '';
  }

  // budgetCategory 이름: 조회할 때 같이 옴 (삭제된 카테고리여도 원래 이름이 옴)
  // → 카테고리 목록을 따로 불러와 id로 찾을 필요가 없어짐
  String get budgetCategoryName => widget.transaction.budgetCategoryName ?? '';

  @override
  Widget build(BuildContext context) {
    final isIncome = transactionType == '수입';
    final isSaving = transactionType == '저축';
    final isInvest = transactionType == '투자';
    final amountColor = isIncome
        ? Colors.blue
        : isSaving || isInvest
        ? Colors.green
        : Colors.red;
    // 수입 +, 지출 -, 저축·투자는 부호 없음 (목록 화면과 같은 규칙)
    final amountPrefix = isIncome
        ? '+'
        : isSaving || isInvest
        ? ''
        : '-';

    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.only(left: 24.0, top: 60.0, right: 24.0, bottom: 24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 상단 타이틀
            Text('거래 상세', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            SizedBox(height: 32),

            // 거래 정보 카드
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.grey[50],
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 거래명 + 카테고리
                  Row(
                    children: [
                      Text(
                        transactionName,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      SizedBox(width: 8),
                      Text(
                        transactionCategory,
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                  SizedBox(height: 16),

                  // 금액
                  Text(
                    '$amountPrefix${transactionPrice.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},')}원',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: amountColor,
                    ),
                  ),
                  SizedBox(height: 16),
                  Divider(color: Colors.grey[200]),
                  SizedBox(height: 16),

                  // 유형
                  _buildDetailRow('유형', transactionType),
                  SizedBox(height: 12),

                  // 자동 거래 표시 (수입을 입력하면 비율대로 만들어진 저축·투자)
                  if (widget.transaction.isAuto) ...[
                    _buildDetailRow('구분', '수입에서 자동 생성'),
                    SizedBox(height: 12),
                  ],

                  // 예산 출처 (수입이 아닐 때만): 예산 카테고리 이름, "저축 봉투에서", "청년미래적금에서"(자산 출금)
                  if (widget.transaction.sourceLabel != null)
                    Column(
                      children: [
                        _buildDetailRow('예산 출처', widget.transaction.sourceLabel!),
                        SizedBox(height: 12),
                      ],
                    ),

                  // 자산 탭에서 입금한 저축이면 넣은 자산
                  if (widget.transaction.type == '저축' &&
                      widget.transaction.assetName != null) ...[
                    _buildDetailRow('넣은 곳', widget.transaction.assetName!),
                    SizedBox(height: 12),
                  ],

                  // 날짜
                  _buildDetailRow('날짜', date),
                  // 미래 날짜로 미리 넣은 거래: 입력한 달 예산에서 빠졌다는 표시
                  if (widget.transaction.budgetMonthIfDifferent != null) ...[
                    SizedBox(height: 12),
                    _buildDetailRow(
                      '예산 반영',
                      '${widget.transaction.budgetMonthIfDifferent!.year}년 '
                          '${widget.transaction.budgetMonthIfDifferent!.month}월 예산 (입력한 달)',
                    ),
                  ],
                  SizedBox(height: 12),

                  // 메모
                  if (memo.isNotEmpty) _buildDetailRow('메모', memo),
                ],
              ),
            ),

            Spacer(),

            // 수정할 수 없는 거래: 어디서 고치는지 안내
            if (widget.transaction.isLocked)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  widget.transaction.isAuto
                      ? '수입에서 자동으로 만들어진 거래라 수정할 수 없어요'
                      : '자산 입출금 거래는 자산 탭의 입출금 내역에서 수정해요',
                  style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                ),
              ),

            // 수정 · 삭제 버튼
            Row(
              children: [
                if (!widget.transaction.isLocked) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _edit,
                      icon: Icon(Icons.edit_outlined, size: 18),
                      label: Text('수정'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.blue,
                        side: BorderSide(color: Colors.blue.withValues(alpha: 0.4)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 12),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _delete,
                    icon: Icon(Icons.delete_outline, size: 18),
                    label: Text('삭제'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                      side: BorderSide(color: Colors.red.withValues(alpha: 0.4)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: 8),

            // 목록 보기 버튼
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: Text('목록 보기'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 수정: 거래 폼으로. 저장했으면(true) 이 화면도 닫아서 목록이 새 값으로 다시 읽히게
  Future<void> _edit() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => TransactionFormScreen(transaction: widget.transaction),
      ),
    );
    if (saved == true && mounted) Navigator.pop(context);
  }

  // 삭제: 한 번 더 물어본 뒤 지우고 이 화면 닫기
  Future<void> _delete() async {
    final t = widget.transaction;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('거래 삭제'),
        content: Text(
          t.type == '수입'
              // 예전 버전에서 수입으로 만들어진 자동 저축·투자가 있으면 같이 지워짐
              ? '${t.title} 삭제할까요?\n이 수입으로 만들어진 자동 저축·투자가 있으면 함께 삭제됩니다.'
              : t.isAssetLinked
              ? '${t.title} 삭제할까요?\n${t.assetName}의 입출금 내역도 함께 삭제됩니다.'
              : '${t.title} 삭제할까요?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('취소')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('삭제', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      await AppRepositories.transactions.deleteTransaction(t.id);
      if (!mounted) return;
      Navigator.pop(context); // 목록으로 (목록이 다시 읽음)
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '삭제에 실패했어요.'))));
    }
  }

  Widget _buildDetailRow(String label, String value) {
    return Row(
      children: [
        SizedBox(
          width: 100,
          child: Text(label, style: TextStyle(color: Colors.grey, fontSize: 13)),
        ),
        Text(value, style: TextStyle(fontSize: 13)),
      ],
    );
  }
}
