// [역할] 금액 입력칸 포매터: 숫자만 받고 세 자리마다 쉼표 (1234567 → 1,234,567)
// - 자산 폼, 입출금 폼이 같이 씀. 값을 읽을 때는 쉼표를 빼고 int.tryParse
// - 커서는 항상 맨 뒤로 (금액은 보통 뒤에서부터 입력하므로)

import 'package:flutter/services.dart';
import 'package:moa/utils/format.dart';

class ThousandsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue();
    // 12자리(천억 원 미만)까지만: int 범위와 화면 폭을 넘지 않게
    final limited = digits.length > 12 ? digits.substring(0, 12) : digits;
    final text = formatNumber(int.parse(limited));
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
