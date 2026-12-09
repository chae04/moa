// [역할] Repository 구현을 앱 전체에 하나씩 나눠 주는 곳
// - 화면은 AppRepositories.categories처럼 가져다 쓰기만 하고, 어떻게 저장되는지 모른다.
// - Spring에서 @Bean/@Service를 컨테이너가 골라 주입해 주는 역할을 손으로 하는 것 (간단한 서비스 로케이터)
// - static final: 처음 접근할 때 한 번 만들어지고 앱이 끝날 때까지 같은 객체 (DB 연결도 하나만 열림)

import 'package:moa/data/local/app_database.dart';
import 'package:moa/data/local/backup_service.dart';
import 'package:moa/data/local/local_asset_repository.dart';
import 'package:moa/data/local/local_category_repository.dart';
import 'package:moa/data/local/local_entry_category_repository.dart';
import 'package:moa/data/local/local_home_repository.dart';
import 'package:moa/data/local/local_ratio_repository.dart';
import 'package:moa/data/local/local_setup.dart';
import 'package:moa/data/local/local_stats_repository.dart';
import 'package:moa/data/local/local_transaction_repository.dart';
import 'package:moa/data/repositories.dart';

class AppRepositories {
  AppRepositories._(); // static으로만 사용

  // 폰 안 DB 연결 (앱 전체에서 하나)
  static final AppDatabase _db = AppDatabase();

  // 홈 집계가 거래 조회를 같이 쓰므로 따로 하나 만들어 둠
  static final LocalTransactionRepository _transactions = LocalTransactionRepository(_db);

  static final CategoryRepository categories = LocalCategoryRepository(_db);
  static final RatioRepository ratios = LocalRatioRepository(_db);
  static final TransactionRepository transactions = _transactions;
  static final HomeRepository home = LocalHomeRepository(_db, _transactions);
  static final StatsRepository stats = LocalStatsRepository(_db);
  static final EntryCategoryRepository entryCategories = LocalEntryCategoryRepository(
    _db,
  );
  static final AssetRepository assets = LocalAssetRepository(_db);

  static LocalSetup get setup => LocalSetup(_db); // 첫 실행 설정
  static BackupService get backup => BackupService(_db); // 백업 내보내기·가져오기
}
