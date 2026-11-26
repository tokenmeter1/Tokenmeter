cmake_minimum_required(VERSION 3.16)
project(tokenmeter-window LANGUAGES CXX)

# The Tokenmeter window: Qt's QML engine opening kde/app/main.qml, and with --tray its icon in the notification area. The Flatpak builds it with the defaults below;
# Linux/install.sh builds it with TOKENMETER_ID=tokenmeter and TOKENMETER_QML_PATH set to its copy of the pages.
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
find_package(Qt6 REQUIRED COMPONENTS Widgets Network DBus Qml Quick)

# The menu entry and icon the window names itself after, and the page it opens.
set(TOKENMETER_ID "io.github.tokenmeter1.tokenmeter" CACHE STRING "Name of the .desktop file and icon")
set(TOKENMETER_QML_PATH "${CMAKE_INSTALL_PREFIX}/share/tokenmeter/app/main.qml" CACHE STRING "The window's main.qml")

add_executable(tokenmeter-window main.cpp onewindow.cpp onewindow.h service.cpp service.h sharepicture.cpp sharepicture.h tray.cpp tray.h)
target_compile_definitions(tokenmeter-window PRIVATE TOKENMETER_ID="${TOKENMETER_ID}" TOKENMETER_QML="${TOKENMETER_QML_PATH}")
target_link_libraries(tokenmeter-window PRIVATE Qt6::Widgets Qt6::Network Qt6::DBus Qt6::Qml Qt6::Quick)
install(TARGETS tokenmeter-window RUNTIME DESTINATION bin)
