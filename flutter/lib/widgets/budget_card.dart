// [역할] 홈 화면의 예산 카테고리 카드 (카테고리 하나 = 카드 하나)
// - 누르면 onTap (홈에서는 그 봉투의 내역 화면)
// - 이름, 남은 돈, "예산 중 몇 % 남음", 남은 비율 바
// - 지난달에서 넘어온 돈·자산에서 채운 돈이 있으면 "예산 56만 원 (지난달 +3만 원, 채운 돈 +3만 원 포함) 중 40% 남음"
// - 다 써서 넘기면 "초과 ○○원"(빨강)과 빈 바

import 'package:flutter/material.dart';
import 'package:moa/utils/format.dart';

class BudgetCard extends StatelessWidget {
  final String name;
  final int remaining; // 남은 돈 (음수면 초과)
  final int budget; // 이번 달 예산 (수입 × 비율)
  final int carryover; // 지난달까지 남은 돈 (마이너스 가능)
  final int filled; // 이번 달 자산에서 꺼내 채운 돈
  final VoidCallback? onTap; // 누르면 (홈: 그 봉투 내역 화면)

  const BudgetCard({
    super.key,
    required this.name,
    required this.remaining,
    required this.budget,
    this.carryover = 0,
    this.filled = 0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final over = remaining < 0;
    final total = budget + carryover + filled; // 이번 달 쓸 수 있는 돈 = 이번 달 예산 + 넘어온 돈 + 채운 돈
    final extras = [
      if (carryover != 0) '지난달 ${formatSignedWon(carryover)}',
      if (filled != 0) '채운 돈 ${formatSignedWon(filled)}',
    ];
    final ratio = total <= 0 ? 0.0 : (remaining / total).clamp(0.0, 1.0); // 남은 비율 0~1

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: Color(0xFFFFF8EE), // 종이 봉투 느낌의 연한 색
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Color(0xFFEADBC8)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  over || remaining == 0 ? Icons.mail_outline : Icons.mail,
                  size: 18,
                  color: Color(0xFFB08968),
                ),
                SizedBox(width: 6),
                Text(name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                Spacer(),
                Text(
                  over ? '초과 ${formatWon(-remaining)}' : formatWon(remaining),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: over ? Colors.red : Colors.black,
                  ),
                ),
              ],
            ),
            SizedBox(height: 4),
            Text(
              extras.isEmpty
                  ? '예산 ${formatWon(budget)} 중 ${(ratio * 100).round()}% 남음'
                  : '예산 ${formatWon(total)} (${extras.join(', ')} 포함) 중 '
                        '${(ratio * 100).round()}% 남음',
              style: TextStyle(fontSize: 11, color: Colors.grey[600]),
            ),
            SizedBox(height: 10),
            // 남은 비율 바 (가득 = 하나도 안 씀, 비어 있음 = 다 씀)
            LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: Color(0xFFEADBC8),
              color: over ? Colors.red : Color(0xFFB08968),
            ),
          ],
        ),
      ),
    );
  }
}
