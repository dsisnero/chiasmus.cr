defines('src/app.ts', main, function, 1, 2).
defines('src/core.ts', hub, function, 5, 7).
defines('src/leaf.ts', leaf, function, 10, 12).
defines('src/unused.ts', unused, function, 20, 22).
calls(main, hub).
calls(hub, leaf).
exports('src/app.ts', main).
entry_point(main).
