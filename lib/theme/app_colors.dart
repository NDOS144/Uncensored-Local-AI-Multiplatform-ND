import 'package:flutter/material.dart';
extension ThemeExt on BuildContext {
 bool get isDark=>Theme.of(this).brightness==Brightness.dark;
 Color get bg=>Theme.of(this).scaffoldBackgroundColor;
 Color get bgSidebar=>isDark?AppColors.darkBgSidebar:AppColors.lightBgSidebar;
 Color get bgPanel=>Theme.of(this).colorScheme.surface;
 Color get bgInput=>isDark?AppColors.darkBgInput:AppColors.lightBgInput;
 Color get bgMsgAi=>isDark?AppColors.darkBgMsgAi:AppColors.lightBgMsgAi;
 Color get bgHover=>isDark?AppColors.darkBgHover:AppColors.lightBgHover;
 Color get border=>Theme.of(this).dividerColor;
 Color get borderFaint=>isDark?AppColors.darkBorderFaint:AppColors.lightBorderFaint;
 Color get text=>isDark?AppColors.darkText:AppColors.lightText;
 Color get textM=>isDark?AppColors.darkTextM:AppColors.lightTextM;
 Color get textD=>isDark?AppColors.darkTextD:AppColors.lightTextD;
}
class AppColors {
 AppColors._();
 static const accent=Color(0xFF168BFF),accentDim=Color(0xFF0872D1),accentHi=Color(0xFF38BDF8);
 static const green=Color(0xFF3FB950),red=Color(0xFFF85149),orange=Color(0xFFE3B341);
 static const darkBg=Color(0xFF0B1221),darkBgSidebar=Color(0xFF0B1221),darkBgPanel=Color(0xFF162238),darkBgInput=Color(0xFF1C2A40),darkBgMsgAi=Color(0xFF162238),darkBgHover=Color(0xFF1C2A40),darkBorder=Color(0xFF2B3B54),darkBorderFaint=Color(0xFF1B2940),darkText=Color(0xFFE6EDF3),darkTextM=Color(0xFF8B9BB0),darkTextD=Color(0xFF53647A);
 static const lightBg=Color(0xFFFFFFFF),lightBgSidebar=Color(0xFFF7F7F8),lightBgPanel=Color(0xFFF7F7F8),lightBgInput=Color(0xFFFFFFFF),lightBgMsgAi=Color(0xFFF7F7F8),lightBgHover=Color(0xFFE5E7EB),lightBorder=Color(0xFFE5E7EB),lightBorderFaint=Color(0xFFF3F4F6),lightText=Color(0xFF0F172A),lightTextM=Color(0xFF475569),lightTextD=Color(0xFF94A3B8);
 static const uncensored=Color(0xFFEF4444),standard=Color(0xFF06B6D4),custom=Color(0xFF22C55E);
 static const accentGradient=LinearGradient(colors:[accent,Color(0xFF38BDF8)],begin:Alignment.topLeft,end:Alignment.bottomRight);
}
