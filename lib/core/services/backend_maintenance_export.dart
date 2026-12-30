import 'dart:ui' show Rect;

import 'package:excel/excel.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../models/backend_maintenance.dart';

/// Exports exactly one visible, revalidated page. Never reads the legacy cache.
class MaintenanceExportService {
  static const _fileName = 'ТО.xlsx';
  static const _mime =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  static List<String> _columns(MaintenanceCycle cycle) {
    final period = cycle.period.toIso8601String().substring(0, 7);
    return [
      cycle.regionName ?? '',
      cycle.stationNumber,
      cycle.stationName,
      cycle.address ?? '',
      cycle.status == MaintenanceStatus.completed
          ? 'выполнено $period'
          : cycle.status.label.toLowerCase(),
      cycle.completedAt?.toUtc().toIso8601String() ?? '',
      period,
      cycle.assigneeName ?? '',
      cycle.completedByName ?? '',
      cycle.id,
      cycle.stationId,
    ];
  }

  static bool unchanged(MaintenancePage screen, MaintenancePage fresh) {
    if (screen.total != fresh.total ||
        screen.currentMonth != fresh.currentMonth ||
        screen.items.length != fresh.items.length) {
      return false;
    }
    for (var index = 0; index < screen.items.length; index++) {
      final old = screen.items[index];
      final next = fresh.items[index];
      if (old.version != next.version ||
          !listEquals(_columns(old), _columns(next))) {
        return false;
      }
    }
    return true;
  }

  static Uint8List encode({
    required MaintenanceQuery query,
    required MaintenancePage page,
    required DateTime checkedAt,
  }) {
    if (page.items.length > MaintenanceQuery.pageSize) {
      throw ArgumentError('Only one maintenance page can be exported');
    }
    final book = Excel.createExcel();
    book.rename(book.getDefaultSheet()!, 'ТО');
    final sheet = book['ТО'];
    void append(Sheet target, List<String> cells) =>
        target.appendRow(cells.map(TextCellValue.new).toList());
    if (page.items.isEmpty) {
      append(sheet, ['Сообщение']);
      append(sheet, ['Нет данных по ТО']);
    } else {
      append(sheet, [
        'region',
        'station_number',
        'name',
        'address',
        'status',
        'date_done',
        'Период',
        'Исполнитель',
        'Выполнил',
        'ID ТО',
        'ID АЗС',
      ]);
      for (final cycle in page.items) {
        append(sheet, _columns(cycle));
      }
      for (var index = 0; index < 11; index++) {
        sheet.setColumnWidth(index, index == 1 || index == 6 ? 18 : 40);
      }
    }
    final info = book['Параметры'];
    info.setColumnWidth(0, 32);
    info.setColumnWidth(1, 44);
    append(info, [
      'Данные проверены по API (UTC)',
      checkedAt.toUtc().toIso8601String(),
    ]);
    append(info, [
      'Файл сформирован (UTC)',
      DateTime.now().toUtc().toIso8601String(),
    ]);
    append(info, ['Записей в файле', '${page.items.length}']);
    append(info, ['Всего по фильтрам', '${page.total}']);
    append(info, ['Статус', query.status?.label ?? 'Все']);
    for (final entry in query.toParams().entries) {
      append(info, [entry.key, entry.value]);
    }
    return Uint8List.fromList(book.encode()!);
  }

  static Future<void> share(Uint8List bytes, Rect origin) async {
    await Share.shareXFiles(
      [XFile.fromData(bytes, mimeType: _mime, name: _fileName)],
      fileNameOverrides: const [_fileName],
      sharePositionOrigin: origin,
    );
  }
}
