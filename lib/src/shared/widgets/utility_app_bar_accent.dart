import 'package:flutter/material.dart';

const PreferredSizeWidget utilityAppBarAccent = PreferredSize(
  preferredSize: Size.fromHeight(2),
  child: ColoredBox(color: Color(0xFF2E7D4F), child: SizedBox(height: 2)),
);

class UtilityRefreshIcon extends StatelessWidget {
  const UtilityRefreshIcon({super.key, required this.isRefreshing});

  final bool isRefreshing;

  @override
  Widget build(BuildContext context) {
    if (!isRefreshing) {
      return const Icon(Icons.refresh);
    }

    return const SizedBox(
      width: 20,
      height: 20,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}
