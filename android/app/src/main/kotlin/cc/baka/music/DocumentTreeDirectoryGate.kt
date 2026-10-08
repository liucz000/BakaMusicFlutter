package cc.baka.music

/** Inspect the provider cursor before emitting any children, regardless of row order.
 * Work is bounded across calls; no whole-directory buffer or document-ID guessing. */
internal class DocumentTreeDirectoryGate {
    enum class State { Checking, Ready, Ignored }
    var state = State.Checking
        private set

    fun advance(budget: Int, nextName: () -> String?, rewind: () -> Unit): State {
        require(budget > 0)
        if (state != State.Checking) return state
        repeat(budget) {
            val name = nextName()
            if (name == null) {
                rewind()
                state = State.Ready
                return state
            }
            if (name == ".nomedia") {
                state = State.Ignored
                return state
            }
        }
        return state
    }
}
