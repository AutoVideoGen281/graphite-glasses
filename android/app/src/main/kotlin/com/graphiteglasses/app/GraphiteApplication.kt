package com.graphiteglasses.app

import android.app.Application

class GraphiteApplication : Application() {
    val model by lazy { GlassesModel(this) }
}
