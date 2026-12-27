"""Share the runner's reading of the checkout across a module of Python tests (TL93)."""
import unittest


def read_checkout_once(ui):
    """Only this checkout stays unchanged. Temporary trees may change between any two questions."""
    checkout = ui.ROOT  # A test can point ROOT itself at a temporary tree.
    fresh = {name: getattr(ui, name) for name in ui._READERS}
    reading = ui.one_reading()
    reading.__enter__()
    # Leaving one_reading restores every original reader, including after a failure.
    unittest.addModuleCleanup(reading.__exit__, None, None, None)

    def for_checkout(cached, original):
        """Keep the normal reader for fixtures, including tests of one_reading itself."""
        def read(root=checkout, **options):
            """Use the runner's cache only for this worktree, with Debug and Release counted apart."""
            return (cached if root == checkout else original)(root, **options)
        return read

    for name, original in fresh.items():
        setattr(ui, name, for_checkout(getattr(ui, name), original))
