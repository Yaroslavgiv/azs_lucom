import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../core/providers/app_providers.dart';

import '../../core/theme/app_colors.dart';
import '../../shared/widgets/app_buttons.dart';

class ExportPage extends ConsumerStatefulWidget {
  const ExportPage({super.key});

  @override
  ConsumerState<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends ConsumerState<ExportPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() fn, String label) async {
    setState(() => _busy = true);
    try {
      await fn();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$label — файл отправлен')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Экспорт Excel',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _busy
              ? const Center(
                  child: CircularProgressIndicator(color: AppColors.accent),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    AppPrimaryButton(
                      label: 'Заявки (заявки.xlsx)',
                      icon: Icons.description_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(s.shareRequests, 'Заявки');
                      },
                    ),
                    const SizedBox(height: 10),
                    AppPrimaryButton(
                      label: 'ТО — все станции (ТО.xlsx)',
                      icon: Icons.build_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(s.shareMaintenance, 'ТО');
                      },
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Заказ оборудования',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                    AppPrimaryButton(
                      label: 'Выгрузка для заказа — СПБ',
                      icon: Icons.shopping_cart_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(
                          () => s.shareEquipmentOrders(regionSpb),
                          'Выгрузка для заказа СПБ',
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    AppPrimaryButton(
                      label: 'Выгрузка для заказа — Новгород',
                      icon: Icons.shopping_cart_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(
                          () => s.shareEquipmentOrders(regionNovgorod),
                          'Выгрузка для заказа Новгород',
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    AppSecondaryButton(
                      label: 'Свежие заявки — СПБ',
                      icon: Icons.new_releases_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(
                          () => s.shareFreshEquipmentOrders(regionSpb),
                          'Свежие заявки СПБ',
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    AppSecondaryButton(
                      label: 'Свежие заявки — Новгород',
                      icon: Icons.new_releases_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(
                          () => s.shareFreshEquipmentOrders(regionNovgorod),
                          'Свежие заявки Новгород',
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    AppPrimaryButton(
                      label: 'Оборудование — все станции (оборудование.xlsx)',
                      icon: Icons.inventory_2_outlined,
                      onPressed: () async {
                        final s = await ref.read(exportServiceProvider.future);
                        await _run(s.shareEquipment, 'Оборудование');
                      },
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
