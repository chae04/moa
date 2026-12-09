// [역할] 자산 탭: 내 자산 목록 (예금, 적금, 파킹통장)
// - 맨 위에 총 자산 = 모든 자산의 현재 금액 합 (이자는 넣지 않음: 아직 받은 돈이 아니므로)
// - 아래는 종류별로 묶음: 적금 → 예금 → 파킹통장 → 투자 (각각 제목에 개수·합계)
// - 카드: 이름, 현재 금액(입출금 합계), 종류·금리·이자 방식·만기일, D-day, 이자
//   - 예금·적금: 지금까지 이자 (세후. 세전·세금은 상세 화면에서)
//   - 파킹통장: 한 달 예상 이자 (세후)
//   - 적금(만기 전): 이번 달 납입 여부
// - 이자 계산은 utils/interest.dart
// - 추가 버튼 → 입력 폼, 카드 누르기 → 상세(입금·출금·내역)

import 'package:flutter/material.dart';
import 'package:moa/constants/colors.dart';
import 'package:moa/data/app_repositories.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/screens/asset/asset_detail_screen.dart';
import 'package:moa/screens/asset/asset_form_screen.dart';
import 'package:moa/utils/error_message.dart';
import 'package:moa/utils/format.dart';
import 'package:moa/utils/interest.dart';

class AssetScreen extends StatefulWidget {
  const AssetScreen({super.key});

  @override
  State<AssetScreen> createState() => _AssetScreenState();
}

class _AssetScreenState extends State<AssetScreen> {
  List<AssetModel> _assets = [];
  bool _loading = true;

  // 목록에서 종류를 보여 주는 순서 (같은 종류 안에서는 저장소 순서 = 만기 가까운 순)
  static const _kindOrder = [
    AssetKind.installment,
    AssetKind.deposit,
    AssetKind.parking,
    AssetKind.invest,
  ];

  // 총 자산 = 모든 자산의 현재 금액 합
  int get _total => _assets.fold(0, (sum, a) => sum + a.balance);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final assets = await AppRepositories.assets.getAssets();
      if (!mounted) return;
      setState(() {
        _assets = assets;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errorMessage(e, '자산을 불러오지 못했어요.'))));
    }
  }

  // 추가 폼 열기. 닫히면 목록을 다시 읽음
  Future<void> _openForm() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => AssetFormScreen()),
    );
    _load();
  }

  // 상세 열기 (입금·출금·수정·삭제는 상세에서). 닫히면 목록을 다시 읽음
  Future<void> _openDetail(AssetModel asset) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => AssetDetailScreen(asset: asset)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.only(left: 24, right: 24, top: 60, bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 제목 + 추가 버튼
            Row(
              children: [
                Text('내 자산', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                Spacer(),
                ElevatedButton.icon(
                  onPressed: () => _openForm(),
                  icon: Icon(Icons.add, size: 16),
                  label: Text('추가'),
                ),
              ],
            ),
            SizedBox(height: 16),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: primaryColor))
                  : ListView(
                      padding: EdgeInsets.zero,
                      children: [
                        _buildTotalCard(),
                        SizedBox(height: 20),
                        if (_assets.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 40),
                            child: Center(
                              child: Text(
                                '아직 등록한 자산이 없어요.\n적금, 예금, 파킹통장을 추가해 보세요.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.grey[500], height: 1.5),
                              ),
                            ),
                          ),
                        // 종류별로 묶어서: 제목(종류 · 합계) + 카드들. 자산이 없는 종류는 건너뜀
                        for (final kind in _kindOrder)
                          if (_assets.any((a) => a.kind == kind)) ...[
                            _buildKindHeader(kind),
                            for (final asset in _assets.where((a) => a.kind == kind))
                              _buildAssetCard(asset),
                          ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // 총 자산 카드 (홈의 일일 예산 카드와 같은 연한 배경)
  Widget _buildTotalCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      decoration: BoxDecoration(
        color: primaryColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('총 자산', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
          SizedBox(height: 4),
          Text(
            formatWon(_total),
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: primaryColor,
            ),
          ),
          SizedBox(height: 2),
          Text(
            '자산 ${_assets.length}개의 현재 금액 합계 (이자 제외)',
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
        ],
      ),
    );
  }

  // 종류 제목 한 줄: "적금 2개                3,500,000원"
  Widget _buildKindHeader(String kind) {
    final group = _assets.where((a) => a.kind == kind);
    final sum = group.fold(0, (total, a) => total + a.balance);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Row(
        children: [
          Text(kind, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          SizedBox(width: 6),
          Text(
            '${group.length}개',
            style: TextStyle(fontSize: 12, color: Colors.grey[500]),
          ),
          Spacer(),
          Text(formatWon(sum), style: TextStyle(fontSize: 13, color: Colors.grey[700])),
        ],
      ),
    );
  }

  // 자산 하나의 카드
  Widget _buildAssetCard(AssetModel asset) {
    final days = asset.daysToMaturity(DateTime.now());
    final rate = asset.interestRate;

    final isParking = asset.kind == AssetKind.parking;

    // 두 번째 줄: "연 3.5% 복리 · 만기 2027.03.01"
    // 종류는 묶음 제목에 있으니 카드에서는 뺌
    final detailParts = [
      if (asset.kind == AssetKind.invest) '투자 계좌',
      if (rate != null)
        '연 ${formatRate(rate)}%${isParking ? '' : ' ${asset.interestType}'}',
      if (!isParking)
        asset.maturityAt == null ? '만기 없음' : '만기 ${formatDate(asset.maturityAt!)}',
    ];
    // 금리·만기가 모두 없으면 빈 줄 대신 "이자 없음"
    final details = detailParts.isEmpty ? '이자 없음' : detailParts.join(' · ');

    // 적금이고 만기 전이면 이번 달 납입 여부
    final now = DateTime.now();
    final showMonthCheck =
        asset.kind == AssetKind.installment && (days == null || days >= 0);
    final paidThisMonth = asset.hasDepositIn(now.year, now.month);

    // 아래쪽: 이자 줄들 (세후). 금리가 없으면 표시 안 함
    final interestRows = <(String, InterestResult)>[
      if (isParking) ...[
        if (monthlyParkingInterest(asset) case final i?) ('한 달 예상 이자', i),
      ] else ...[
        if (accruedInterest(asset, now) case final i?) ('지금까지 이자', i),
      ],
    ];

    return GestureDetector(
      onTap: () => _openDetail(asset),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: Colors.grey[50],
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey[200]!),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    asset.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  formatWon(asset.balance),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    details,
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                ),
                if (showMonthCheck) ...[
                  _buildChip(
                    paidThisMonth ? '이번 달 납입' : '이번 달 미납',
                    paidThisMonth ? Colors.green[700]! : primaryColor,
                  ),
                  SizedBox(width: 4),
                ],
                if (days != null) _buildDdayChip(days),
              ],
            ),
            if (interestRows.isNotEmpty) ...[
              SizedBox(height: 8),
              for (final (label, interest) in interestRows)
                _buildInterestRow(label, interest),
            ],
          ],
        ),
      ),
    );
  }

  // 만기까지 남은 날 표시: D-30 / D-Day / 만기 지남
  Widget _buildDdayChip(int days) {
    final String label;
    final Color color;
    if (days > 0) {
      label = 'D-$days';
      color = days <= 30 ? primaryColor : Colors.grey[700]!; // 한 달 안에 만기면 강조
    } else if (days == 0) {
      label = 'D-Day';
      color = primaryColor;
    } else {
      label = '만기 지남';
      color = Colors.grey[500]!;
    }
    return _buildChip(label, color);
  }

  // 작은 둥근 표시 (D-day, 이번 달 납입)
  Widget _buildChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }

  // 이자 한 줄 (세후): "지금까지 이자            +12,345원"
  Widget _buildInterestRow(String label, InterestResult interest) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
          Spacer(),
          Text(
            '+${formatWon(interest.afterTax)}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: Colors.green[700],
            ),
          ),
        ],
      ),
    );
  }
}
