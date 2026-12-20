package org.localsend.localsend_app

import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/// fork: Quick Settings tile that switches background receiving on and off. Runs in the app's process,
/// unlike [QuickTileService], so it can start and stop [ReceiverService] directly.
class ReceiverTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        update()
    }

    override fun onClick() {
        super.onClick()
        val on = !ForkSettings.get(this, ForkSettings.BACKGROUND)
        ForkSettings.set(this, ForkSettings.BACKGROUND, on)
        if (on) ReceiverService.start(this) else ReceiverService.stop(this)
        update()
    }

    private fun update() {
        val tile = qsTile ?: return
        tile.state = if (ForkSettings.get(this, ForkSettings.BACKGROUND)) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.updateTile()
    }
}
