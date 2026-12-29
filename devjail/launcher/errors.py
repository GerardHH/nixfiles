"""The error that ends the launcher."""


class DevjailError(Exception):
    """The launcher refuses or fails: main logs why, and exits with 1.

    An exception rather than an exit on the spot, so what needs undoing on
    the way out is undone by the code that did it.
    """
