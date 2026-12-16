// [역할] 자산 추가·정보 수정 폼 (자산 탭 → 추가 / 자산 상세 → 연필)
// - 입력: 이름, 종류(예금/적금/파킹통장), 개설일, 만기일(선택), 이자(없음/단리/복리) + 금리(연 %)·과세 유형, 초기 금액(종류 바로 아래), 지금까지 넣은 횟수(적금만, 선택), 메모(선택)
// - 초기 금액 = 등록할 때 이미 들어 있던 돈. 수정 폼에서도 고칠 수 있음 (그 뒤의 돈은 상세의 입금·출금으로)
// - 투자 계좌는 만기일·이자 칸이 없음. 파킹통장은 만기일을 숨기고 이자는 없음/있음만 (한 달 예상 이자만 보여 주므로). 이자 "없음"이면 금리·과세 칸도 숨김
// - 수정 모드면 아래에 삭제 버튼. 삭제하면 'deleted'를 돌려줘서 상세 화면도 닫힘
// - 규칙 검사(이름 20자, 만기일 ≥ 개설일 등)는 저장소가 하고, 어기면 그 문구를 스낵바로 보여 줌

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/constants/styles.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/utils/format.dart';
import 'package:moa/utils/interest.dart' show monthlyDueCount;
import 'package:moa/widgets/date_pick_dialog.dart';
import 'package:moa/widgets/thousands_formatter.dart';

class AssetFormScreen extends StatefulWidget {
  final AssetModel? asset; // null이면 새 자산 추가, 있으면 수정
  const AssetFormScreen({super.key, this.asset});

  @override
  State<AssetFormScreen> createState() => _AssetFormScreenState();
}

class _AssetFormScreenState extends State<AssetFormScreen> {
  final _name = TextEditingController();
  final _rate = TextEditingController();
  final _amount = TextEditingController(); // 초기 금액
  final _count = TextEditingController(); // 적금: 초기 금액을 몇 번에 나눠 넣었나
  final _memo = TextEditingController();

  String _kind = AssetKind.deposit;
  String _interestType = InterestType.simple;
  bool _hasInterest = true; // false = 이자 없음 (금리를 저장하지 않음 → 이자 계산 안 함)
  String _taxType = TaxType.normal;

  DateTime _openedAt = DateTime.now(); // 새 자산은 오늘로 시작
  DateTime? _maturityAt; // null = 만기 없음
  bool _saving = false;

  bool get _isEdit => widget.asset != null;
  bool get _isParking => _kind == AssetKind.parking;
  bool get _isInvest => _kind == AssetKind.invest; // 투자 계좌: 만기·이자 칸 없음

  // 선택지 한 줄: "종류  [예금] [적금] [파킹통장]"
  Widget _buildChoices(
    String label,
    List<String> options,
    String selected,
    ValueChanged<String> onSelected,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(label, style: TextStyle(fontSize: 13, color: Colors.grey[700])),
        ),
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final option in options)
                ChoiceChip(
                  label: Text(option, style: TextStyle(fontSize: 13)),
                  selected: option == selected,
                  onSelected: (_) => onSelected(option),
                  selectedColor: primaryColor.withValues(alpha: 0.15),
                  backgroundColor: Colors.white,
                  showCheckmark: false,
                  side: BorderSide(
                    color: option == selected ? primaryColor : Colors.grey[300]!,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    final a = widget.asset;
    if (a != null) {
      _name.text = a.name;
      _openedAt = a.openedAt;
      _maturityAt = a.maturityAt;
      _rate.text = a.interestRate == null ? '' : formatRate(a.interestRate!);
      _count.text = a.initialAmount == 0 ? '' : '${a.initialCount}'; // 저장된 초기 내역 수
      _amount.text = a.initialAmount == 0 ? '' : formatNumber(a.initialAmount);
      _memo.text = a.memo ?? '';
      _kind = a.kind;
      _interestType = a.interestType;
      _hasInterest = a.interestRate != null; // 금리가 없던 자산은 "없음"으로
      _taxType = a.taxType;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    _amount.dispose();
    _count.dispose();
    _memo.dispose();
    super.dispose();
  }

  Future<void> _pickOpenedAt() async {
    final picked = await showDatePickDialog(
      context,
      initialDate: _openedAt,
      firstDate: DateTime(2000), // 오래전에 만든 통장도 적을 수 있게
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
    );
    if (picked != null) setState(() => _openedAt = picked);
  }

  Future<void> _pickMaturityAt() async {
    final picked = await showDatePickDialog(
      context,
      // 처음 고를 때는 개설일 1년 뒤에서 시작 (적금·예금은 1년짜리가 흔함)
      initialDate:
          _maturityAt ?? DateTime(_openedAt.year + 1, _openedAt.month, _openedAt.day),
      firstDate: _openedAt, // 개설일보다 앞은 고를 수 없게
      lastDate: DateTime(DateTime.now().year + 30, 12, 31),
    );
    if (picked != null) setState(() => _maturityAt = picked);
  }

  Future<void> _save() async {
    // 초기 금액: 쉼표를 빼고 숫자로. 비어 있으면 0 (새로 만든 통장)
    final initialAmount = int.tryParse(_amount.text.replaceAll(',', '')) ?? 0;
    // 금리: 이자 "없음"이면 null. 이자가 있으면 숫자로 꼭 입력
    double? rate;
    if (_hasInterest && !_isInvest) {
      rate = double.tryParse(_rate.text.trim());
      if (rate == null) {
        _showMessage('금리를 입력해주세요. 예: 3.5 (이자가 없으면 "없음"을 고르세요)');
        return;
      }
    }

    // 넣은 횟수: 적금일 때만, 비우면 null → 개설일부터 오늘까지 매달 넣은 것으로
    final count = _kind == AssetKind.installment ? int.tryParse(_count.text) : null;

    final asset = AssetModel(
      id: widget.asset?.id ?? 0,
      name: _name.text,
      kind: _kind,
      openedAt: _openedAt,
      maturityAt: _maturityAt,
      interestRate: rate,
      interestType: _interestType,
      taxType: _taxType,
      memo: _memo.text,
    );

    setState(() => _saving = true);
    try {
      if (_isEdit) {
        await AppRepositories.assets.updateAsset(
          asset,
          initialAmount: initialAmount,
          initialCount: count,
        );
      } else {
        await AppRepositories.assets.addAsset(
          asset,
          initialAmount: initialAmount,
          initialCount: count,
        );
      }
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage(errorMessage(e, '저장에 실패했어요.'));
    }
  }

  Future<void> _delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        content: Text(
          '"${widget.asset!.name}"을(를) 삭제할까요?\n입출금 내역도 같이 지워져요.\n(입금하며 만든 저축 거래는 가계부에 남아요)',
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
      await AppRepositories.assets.deleteAsset(widget.asset!.id);
      if (!mounted) return;
      Navigator.pop(context, 'deleted'); // 상세 화면도 닫히게 알림
    } catch (e) {
      if (!mounted) return;
      _showMessage(errorMessage(e, '삭제에 실패했어요.'));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // 입력칸 (키보드가 올라와도 가려지지 않게 스크롤)
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag, // 스크롤하면 키보드 내림
                padding: const EdgeInsets.fromLTRB(32, 40, 32, 16),
                children: [
                  Text(
                    _isEdit ? '자산 수정' : '자산 추가',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 32),

                  // 이름
                  TextField(
                    controller: _name,
                    decoration: inputDecoration(
                      '이름 (20자)',
                    ).copyWith(hintText: '예: 청년미래적금'),
                    maxLength: 20,
                    autofocus: !_isEdit,
                    textInputAction: TextInputAction.next,
                  ),
                  SizedBox(height: 4),

                  // 종류
                  _buildChoices(
                    '종류',
                    AssetKind.all,
                    _kind,
                    (v) => setState(() => _kind = v),
                  ),
                  SizedBox(height: 20),

                  // 초기 금액: 등록할 때 이미 들어 있던 돈 (추가·수정 모두)
                  // - 예산에서 빼지 않는 "초기 금액" 내역으로 기록됨. 그 뒤의 돈은 상세 화면의 입금·출금으로
                  // - 적금은 아래 "넣은 횟수"만큼 개설일부터 매달 나눠 넣은 것으로 기록 (이자 계산이 실제와 비슷해지게)
                  TextField(
                    controller: _amount,
                    decoration: inputDecoration('초기 금액').copyWith(
                      suffixText: '원',
                      hintText: '등록할 때 들어 있는 돈 (새 통장이면 비워 두세요)',
                      helperText: _isEdit
                          ? '등록할 때 있던 돈만 적어요. 앱에서 입금·출금한 돈은 따로 더하고 빼져요'
                          : '예산에서는 빠지지 않아요. 앞으로 넣는 돈은 상세 화면의 [입금]으로',
                      helperMaxLines: 2,
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [ThousandsFormatter()],
                    textInputAction: TextInputAction.next,
                  ),
                  SizedBox(height: 20),

                  // 넣은 횟수 (적금만, 선택): 초기 금액을 몇 번에 나눠 넣었나 → 이자 계산용
                  // - 금액은 달마다 다를 수 있으니 횟수만 받고, 초기 금액을 똑같이 나눔
                  if (_kind == AssetKind.installment) ...[
                    TextField(
                      controller: _count,
                      decoration: inputDecoration('지금까지 넣은 횟수 (선택)').copyWith(
                        suffixText: '번',
                        // 예: 초기 금액 450만 원, 9번 → 개설일부터 매달 50만 원씩 넣은 것으로 이자 계산
                        helperText:
                            '이자 계산용: 초기 금액을 이 횟수로 나눠 매달 넣은 것으로 봐요 '
                            '(비우면 ${monthlyDueCount(_openedAt, DateTime.now())}번)',
                        helperMaxLines: 2,
                      ),
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(3),
                      ],
                      textInputAction: TextInputAction.next,
                    ),
                    SizedBox(height: 20),
                  ],

                  // 개설일
                  GestureDetector(
                    onTap: _pickOpenedAt,
                    child: InputDecorator(
                      decoration: inputDecoration('개설일'),
                      child: Text(formatDate(_openedAt), style: TextStyle(fontSize: 14)),
                    ),
                  ),
                  SizedBox(height: 20),

                  // 만기일 (선택, 파킹통장·투자는 없음). 고른 뒤에는 오른쪽 X로 "만기 없음"으로 되돌림
                  if (!_isParking && !_isInvest) ...[
                    GestureDetector(
                      onTap: _pickMaturityAt,
                      child: InputDecorator(
                        decoration: inputDecoration('만기일 (선택)').copyWith(
                          suffixIcon: _maturityAt == null
                              ? null
                              : IconButton(
                                  icon: Icon(Icons.close, size: 18),
                                  onPressed: () => setState(() => _maturityAt = null),
                                ),
                        ),
                        child: Text(
                          _maturityAt == null ? '만기 없음' : formatDate(_maturityAt!),
                          style: TextStyle(
                            fontSize: 14,
                            color: _maturityAt == null ? Colors.grey : null,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: 20),
                  ],

                  // 이자: 없음 / 단리 / 복리 (파킹통장은 없음 / 있음. 한 달 예상 이자만 보여 주므로 방식이 필요 없음)
                  // 투자 계좌는 이자 칸 없음
                  if (!_isInvest)
                    _buildChoices(
                      '이자',
                      _isParking ? const ['없음', '있음'] : ['없음', ...InterestType.all],
                      !_hasInterest ? '없음' : (_isParking ? '있음' : _interestType),
                      (v) => setState(() {
                        _hasInterest = v != '없음';
                        if (InterestType.all.contains(v)) _interestType = v;
                      }),
                    ),
                  if (!_isInvest) SizedBox(height: 16),

                  // 이자가 있을 때만: 금리, 과세
                  if (_hasInterest && !_isInvest) ...[
                    // 금리: 숫자와 소수점 둘째 자리까지만
                    TextField(
                      controller: _rate,
                      decoration: inputDecoration(
                        '금리 (연 %)',
                      ).copyWith(hintText: '예: 3.5', suffixText: '%'),
                      keyboardType: TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp(r'^\d{0,3}(\.\d{0,2})?'),
                        ),
                      ],
                      textInputAction: TextInputAction.next,
                    ),
                    SizedBox(height: 16),
                    _buildChoices(
                      '과세',
                      TaxType.all,
                      _taxType,
                      (v) => setState(() => _taxType = v),
                    ),
                    SizedBox(height: 20),
                  ],

                  // 메모 (선택)
                  TextField(
                    controller: _memo,
                    decoration: inputDecoration('메모 (선택)'),
                    keyboardType: TextInputType.multiline,
                    maxLines: 3,
                  ),

                  if (_isEdit) ...[
                    SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _saving ? null : _delete,
                        icon: Icon(Icons.delete_outline, color: Colors.red, size: 18),
                        label: Text('삭제', style: TextStyle(color: Colors.red)),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // 버튼 (거래 폼과 같은 모양)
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
                          : Text('저장'),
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
