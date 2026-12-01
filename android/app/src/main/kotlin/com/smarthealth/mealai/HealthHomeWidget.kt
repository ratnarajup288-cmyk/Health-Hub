package com.smarthealth.mealai

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

class HealthHomeWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.health_widget).apply {
                val stats = widgetData.getString("widget_stats", "Steps: 0 | Burned: 0 kcal")
                val balance = widgetData.getString("widget_balance", "Eaten: 0 kcal | Water: 0 ml")
                setTextViewText(R.id.widget_stats, stats)
                setTextViewText(R.id.widget_balance, balance)
            }
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
