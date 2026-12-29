# neotest-testmate

## Why

Some teams integrate their C++ unit tests with the VSCode plugin
[TestMate C++](https://github.com/matepek/vscode-catch2-test-adapter). This
adapter runs such tests from nvim.
[neotest-ctest](https://github.com/orjangj/neotest-ctest) doesn't work for that
setup, through no fault of its own: putting all the tests in a single test
binary doesn't play well with CTest.
