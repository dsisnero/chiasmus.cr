defines('src/app.ts', main, function, 1, 2).
defines('src/leaf.ts', leaf, function, 10, 12).
defines('src/unused.ts', unused, function, 20, 22).
calls(main, leaf).
exports('src/app.ts', main).
entry_point(main).
