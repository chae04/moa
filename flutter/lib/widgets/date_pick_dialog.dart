// [역할] 날짜 고르기 다이얼로그 (달력 + 취소/확인)
// - 거래 폼과 자산 폼이 같이 쓴다.
// - 확인을 누르면 고른 날짜, 취소하거나 바깥을 누르면 null

import 'package:flutter/material.dart';
import 'package:moa/constants/colors.dart';

Future<DateTime?> showDatePickDialog(
  BuildContext context, {
  required DateTime initialDate,
  required DateTime firstDate, // 고를 수 있는 가장 이른 날
  required DateTime lastDate, // 고를 수 있는 가장 늦은 날
}) {
  // 처음 날짜가 범위 밖이면 CalendarDatePicker가 에러를 내므로 범위 안으로 맞춤
  var initial = initialDate;
  if (initial.isBefore(firstDate)) initial = firstDate;
  if (initial.isAfter(lastDate)) initial = lastDate;

  return showDialog<DateTime>(
    context: context,
    builder: (context) {
      DateTime tempDate = initial; // 확인을 누르기 전까지 고른 날짜
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: Colors.white,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CalendarDatePicker(
                initialDate: initial,
                firstDate: firstDate,
                lastDate: lastDate,
                onDateChanged: (date) => tempDate = date,
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text('취소')),
                  TextButton(
                    onPressed: () => Navigator.pop(context, tempDate),
                    child: Text('확인', style: TextStyle(color: primaryColor)),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
