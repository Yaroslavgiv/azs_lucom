import 'dart:ui' show Rect;

import 'package:excel/excel.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../models/backend_report.dart';

/// Exports an already checked server page. No access to local application data.
class ExportService {
  static const _mime =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  static String filename(ReportKind kind) =>
      kind == ReportKind.requests ? 'заявки.xlsx' : 'оборудование.xlsx';

  static Uint8List encode(ReportPage page) {
    final book = Excel.createExcel();
    final kind = page.query.kind;
    book.rename(book.getDefaultSheet()!, kind.label);
    final sheet = book[kind.label];
    void append(Sheet target, List<String> values) {
      target.appendRow(values.map(TextCellValue.new).toList());
    }

    void row(List<String> cells) => append(sheet, cells);
    if (page.items.isEmpty) {
      row(['Сообщение']);
      row(['Нет записей по заданным фильтрам']);
    } else if (kind == ReportKind.requests) {
      row([
        'region',
        'station_number',
        'type',
        'request_type',
        'description',
        'date_created',
        'Статус',
        'Исполнитель',
        'Критическая',
        'Срок (UTC)',
        'ID заявки',
        'ID АЗС',
        'Версия',
      ]);
      for (final item in page.items) {
        // No independently defined legacy "type" in the API.
        row([
          item.regionCode,
          item.number,
          '',
          item.category,
          item.description,
          item.recordedAt.toIso8601String(),
          item.statusLabel,
          item.assigneeName ?? '',
          item.critical ? 'Да' : 'Нет',
          item.dueAt?.toIso8601String() ?? '',
          item.id,
          item.stationId,
          '${item.version}',
        ]);
      }
    } else {
      String? last;
      for (final item in page.items) {
        if (last != item.stationId) {
          row(['№ ${item.number} — ${item.name}']);
          row([
            [item.regionName, ?item.address].join(', '),
          ]);
          row([
            'Категория',
            'Описание',
            'Количество',
            'Серийный номер',
            'Состояние',
            'Изменено (UTC)',
            'ID оборудования',
            'ID АЗС',
            'Версия',
          ]);
          last = item.stationId;
        }
        row([
          item.category,
          item.description,
          '${item.quantity}',
          item.serialNumber ?? '',
          item.condition ?? '',
          item.recordedAt.toIso8601String(),
          item.id,
          item.stationId,
          '${item.version}',
        ]);
      }
    }
    for (var i = 0; i < sheet.maxColumns; i++) {
      sheet.setColumnWidth(i, i == 4 || i == 0 ? 48 : 30);
    }
    final info = book['Параметры'];
    info.setColumnWidth(0, 36);
    info.setColumnWidth(1, 44);
    append(info, [
      'Данные проверены по API (UTC)',
      page.checkedAt.toIso8601String(),
    ]);
    append(info, [
      'Файл сформирован (UTC)',
      DateTime.now().toUtc().toIso8601String(),
    ]);
    append(info, ['Часовой пояс периода', page.timezone]);
    append(info, [
      'Период по дате',
      kind == ReportKind.requests ? 'Создание заявки' : 'Изменение карточки',
    ]);
    append(info, ['Записей в файле', '${page.items.length}']);
    append(info, ['Всего по фильтрам', '${page.total}']);
    for (final filter in page.query.params().entries) {
      append(info, [filter.key, filter.value]);
    }
    return Uint8List.fromList(book.encode()!);
  }

  static Future<void> share(ReportPage page, Rect origin) async {
    final name = filename(page.query.kind);
    await Share.shareXFiles(
      [XFile.fromData(encode(page), mimeType: _mime, name: name)],
      fileNameOverrides: [name],
      sharePositionOrigin: origin,
    );
  }
}
