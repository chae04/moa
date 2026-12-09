// [역할] 자산 상세 (자산 탭 → 자산 카드 누르기)
// - 위: 현재 금액, 종류·금리·만기, 이자(예금·적금: 지금까지 이자 / 파킹통장: 한 달 예상 이자)
// - [입금] [출금] [옮기기] 버튼 → 입출금 폼 (옮기기 = 출금 폼을 "다른 자산으로 옮기기"로 시작)
// - 적금이면 "이번 달 납입" 여부
// - 아래: 입출금 내역 (최근 순, 달별로 묶음)
//   - 누르면 수정 (옮기기를 받은 쪽에서 누르면 보낸 쪽 자산의 폼으로 열림)
//   - 길게 누르면 삭제 (연결된 거래·옮기기 짝도 같이 삭제)
// - 오른쪽 위 연필 → 정보 수정 폼 (삭제도 거기서)

import 'package:flutter/material.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/screens/asset/asset_entry_form_screen.dart';
import 'package:moa/screens/asset/asset_form_screen.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/utils/format.dart';
import 'package:moa/utils/interest.dart';

class AssetDetailScreen extends StatefulWidget {
  final AssetModel asset; // 목록에서 넘겨받은 값 (화면이 열리면 바로 다시 읽음)
  const AssetDetailScreen({super.key, required this.asset});

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  late AssetModel _asset = widget.asset;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final asset = await AppRepositories.assets.getAsset(_asset.id);
      if (!mounted) return;
      setState(() => _asset = asset);
    } catch (e) {
      if (!mounted) return;
      _showMessage(errorMessage(e, '자산을 불러오지 못했어요.'));
    }
  }

  Future<void> _openEntryForm(bool isDeposit, {bool transfer = false}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AssetEntryFormScreen(
          asset: _asset,
          isDeposit: isDeposit,
          startWithTransfer: transfer,
        ),
      ),
    );
    _reload();
  }

  Future<void> _openEditForm() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => AssetFormScreen(asset: _asset)),
    );
    if (!mounted) return;
    if (result == 'deleted') {
      Navigator.pop(context); // 자산을 지웠으면 상세도 닫고 목록으로
      return;
    }
    _reload();
  }

  // 내역 수정 폼 열기
  Future<void> _editEntry(AssetEntryModel entry) async {
    // 초기 금액 내역은 자산 수정 폼의 "초기 금액"으로 고침 (매달 나눠진 내역을 한 번에 다시 만듦)
    if (entry.isInitial) {
      await _openEditForm();
      return;
    }
    var asset = _asset;
    var target = entry;
    if (entry.isTransfer) {
      final peerAssetId = entry.peerAssetId;
      if (peerAssetId == null) {
        _showMessage('옮긴 상대 자산이 지워져서 수정할 수 없어요. 길게 눌러 지운 뒤 다시 넣어주세요.');
        return;
      }
      if (entry.amount > 0) {
        // 받은 쪽 내역: 옮기기는 보낸 쪽 기준으로 고치므로 보낸 자산과 그 내역으로 바꿔서 엶
        try {
          asset = await AppRepositories.assets.getAsset(peerAssetId);
        } catch (e) {
          if (!mounted) return;
          _showMessage(errorMessage(e, '자산을 불러오지 못했어요.'));
          return;
        }
        target = asset.entries.firstWhere((e) => e.id == entry.peerEntryId);
      }
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AssetEntryFormScreen(
          asset: asset,
          isDeposit: target.amount > 0,
          entry: target,
        ),
      ),
    );
    _reload();
  }

  Future<void> _deleteEntry(AssetEntryModel entry) async {
    final linked = entry.transactionId != null;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        content: Text(
          '${formatDate(entry.date)} ${entry.amount > 0 ? '입금' : '출금'} '
          '${formatWon(entry.amount.abs())}을 지울까요?'
          '${linked ? '\n가계부의 거래도 같이 지워져요.' : ''}'
          '${entry.isTransfer ? '\n옮긴 상대 자산의 내역도 같이 지워져요.' : ''}',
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
      await AppRepositories.assets.deleteEntry(entry.id);
      _reload();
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
    final entries = _asset.entries.reversed.toList(); // 최근 순
    return Scaffold(
      appBar: AppBar(
        title: Text(_asset.name, style: TextStyle(fontSize: 17)),
        actions: [IconButton(onPressed: _openEditForm, icon: Icon(Icons.edit_outlined))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
        children: [
          _buildSummary(),
          SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _openEntryForm(true),
                  icon: Icon(Icons.add, size: 18),
                  label: Text('입금'),
                ),
              ),
              SizedBox(width: 8),
              // 돈이 없으면 빼거나 옮길 수 없음
              Expanded(
                child: _outlinedButton(
                  Icons.remove,
                  '출금',
                  _asset.balance > 0 ? () => _openEntryForm(false) : null,
                ),
              ),
              SizedBox(width: 8),
              Expanded(
                child: _outlinedButton(
                  Icons.swap_horiz,
                  '옮기기',
                  _asset.balance > 0 ? () => _openEntryForm(false, transfer: true) : null,
                ),
              ),
            ],
          ),
          SizedBox(height: 28),
          Text('입출금 내역', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          SizedBox(height: 4),
          Text(
            '누르면 수정, 길게 누르면 삭제',
            style: TextStyle(fontSize: 11, color: Colors.grey[500]),
          ),
          SizedBox(height: 8),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Center(
                child: Text('아직 입출금 내역이 없어요.', style: TextStyle(color: Colors.grey[500])),
              ),
            ),
          for (var i = 0; i < entries.length; i++) ...[
            // 달이 바뀌는 곳에 "2026년 12월" 머리글
            if (i == 0 ||
                entries[i].date.month != entries[i - 1].date.month ||
                entries[i].date.year != entries[i - 1].date.year)
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Text(
                  '${entries[i].date.year}년 ${entries[i].date.month}월',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
              ),
            _buildEntry(entries[i]),
          ],
        ],
      ),
    );
  }

  // 테두리 버튼 (출금, 옮기기)
  Widget _outlinedButton(IconData icon, String label, VoidCallback? onPressed) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: primaryColor,
        side: BorderSide(color: primaryColor.withValues(alpha: 0.5)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
    );
  }

  // 위쪽 요약 카드
  Widget _buildSummary() {
    final asset = _asset;
    final now = DateTime.now();
    final isParking = asset.kind == AssetKind.parking;
    final rate = asset.interestRate;
    final days = asset.daysToMaturity(now);
    // 이자 줄들: (이름, 값, 한 줄 설명)
    final interestRows = <(String, InterestResult, String)>[
      if (isParking) ...[
        if (monthlyParkingInterest(asset) case final i?)
          ('한 달 예상 이자', i, '지금 금액 그대로 한 달 두면'),
      ] else ...[
        if (accruedInterest(asset, now) case final i?)
          ('지금까지 이자', i, days != null && days < 0 ? '만기일까지' : '넣은 날부터 오늘까지'),
      ],
    ];

    final details = [
      asset.kind,
      if (rate != null)
        '연 ${formatRate(rate)}%${isParking ? '' : ' ${asset.interestType}'}',
      if (asset.kind != AssetKind.invest) rate == null ? '이자 없음' : asset.taxType,
      '개설 ${formatDate(asset.openedAt)}',
      if (asset.maturityAt != null)
        '만기 ${formatDate(asset.maturityAt!)}${days != null && days >= 0 ? ' (D-$days)' : ' (지남)'}',
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: BoxDecoration(
        color: primaryColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('현재 금액', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
          SizedBox(height: 4),
          Text(
            formatWon(asset.balance),
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: primaryColor,
            ),
          ),
          SizedBox(height: 6),
          Text(
            details,
            style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4),
          ),
          if (asset.kind == AssetKind.installment && (days == null || days >= 0)) ...[
            SizedBox(height: 8),
            _buildMonthCheck(asset.hasDepositIn(now.year, now.month)),
          ],
          if (interestRows.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Divider(height: 1, color: primaryColor.withValues(alpha: 0.12)),
            ),
          for (final (label, interest, note) in interestRows) ...[
            Row(
              children: [
                Text(label, style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                Spacer(),
                Text(
                  '+${formatWon(interest.afterTax)}',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.green[700],
                  ),
                ),
              ],
            ),
            SizedBox(height: 2),
            // 계산 조건 + 세전·세금 (세후 금액이 위의 큰 숫자)
            Text(
              '$note · 세전 ${formatWon(interest.beforeTax)} − 세금 ${formatWon(interest.tax)}',
              style: TextStyle(fontSize: 11, color: Colors.grey[500]),
            ),
            SizedBox(height: 10),
          ],
          if ((asset.memo ?? '').isNotEmpty) ...[
            SizedBox(height: 10),
            Text(asset.memo!, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
          ],
        ],
      ),
    );
  }

  // 적금 이번 달 납입 여부
  Widget _buildMonthCheck(bool paid) {
    final color = paid ? Colors.green[700]! : primaryColor;
    return Row(
      children: [
        Icon(paid ? Icons.check_circle : Icons.error_outline, size: 16, color: color),
        SizedBox(width: 4),
        Text(
          paid ? '이번 달 납입 완료' : '이번 달 아직 안 넣었어요',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color),
        ),
      ],
    );
  }

  // 입출금 내역 한 줄
  Widget _buildEntry(AssetEntryModel entry) {
    final isDeposit = entry.amount > 0;
    return InkWell(
      onTap: () => _editEntry(entry),
      onLongPress: () => _deleteEntry(entry),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(
                '${entry.date.month}.${entry.date.day.toString().padLeft(2, '0')}',
                style: TextStyle(fontSize: 13, color: Colors.grey[600]),
              ),
            ),
            Expanded(
              child: Text(
                entry.sourceLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13),
              ),
            ),
            Text(
              '${isDeposit ? '+' : '−'}${formatWon(entry.amount.abs())}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: isDeposit ? Colors.green[700] : Colors.red,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
