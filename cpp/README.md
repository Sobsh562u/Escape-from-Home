# 逃家游戏 · C++ 版

和 C 版、Python 版、网页版同一套数值与规则，C++ 重写，单文件、零第三方依赖。代码按 **C++11 兼容** 写的（没用 `std::clamp` 之类的新东西），所以 Dev-C++ / 小熊猫 C++ 自带的旧编译器、默认标准下也能直接编过。

## 编译

**GCC / Clang**

```bash
g++ -std=c++17 -O2 -o escape-home EscapeHome.cpp
./escape-home
```

**CMake**

```bash
cmake -S . -B build
cmake --build build -j
./build/escape-home
```

**Windows（MinGW）**

```bash
x86_64-w64-mingw32-g++ -std=c++17 -O2 -static -o 逃家游戏.exe EscapeHome.cpp
```

静态链接的原因是省得玩家再装运行库；控制台编码在程序里已经切成 UTF-8，中文不会乱码。

**Windows（MSVC）**

```bat
cl /std:c++17 /utf-8 /O2 EscapeHome.cpp
```

`/utf-8` 不能省，否则源码里的中文会被按 GBK 解析。

## 用法

```bash
./escape-home              # 菜单选难度
./escape-home -m orig      # 原始版
./escape-home -m revert    # 反转版
./escape-home -m hard      # 困难版
./escape-home -m limit     # 极限版
./escape-home -m run       # 跑路版
./escape-home -m endless   # 无尽版
```

游戏内操作：**回车考试 / `跑` 逃跑 / `110` 报警 / `12345678` 作者模式 / `导出` 存档 / `导入` 存档**。

## 和 C 版的差异

- 随机数用 `std::mt19937`（`random_device` 播种），不再依赖 `rand()`
- 存档写入用 `std::ofstream`，导入用同一套轻量字段解析，**`packVersion: 2` 字段与网页版 / C 版完全一致**，三端存档可以互相拖
- 用 `std::clamp` 统一血条边界，`std::string` 管输入，长名字、长路径不会被 128 字节截断
- Windows 下自动 `SetConsoleOutputCP(CP_UTF8)`，控制台不会显示半个汉字

## 没做的

- **联网上榜**：C 版把 Supabase 的公开密钥编进了二进制，任何人都能从 `.exe` 里抠出来。C++ 版故意不带联网，要上榜去网页版。这是取舍，不是遗漏。
- **加密存档**：加密包只有网页版能解，这里读到 `"encrypted": true` 会直接拒绝并提示。

## 授权

MIT，见仓库根目录 `LICENSE`。
