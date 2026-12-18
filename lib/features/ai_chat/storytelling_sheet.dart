import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'ai_chat_sheet.dart';

class GoalCompanionSheet extends StatelessWidget {
  const GoalCompanionSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final height = screenHeight < 700 ? screenHeight * 0.9 : 620.0;
    return SafeArea(
      top: false,
      child: Container(
        height: height,
        decoration: const BoxDecoration(
          color: AppPalette.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: AiChatPanel(
          onClose: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}
