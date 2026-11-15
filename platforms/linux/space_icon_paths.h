#ifndef AVEN_LINUX_SPACE_ICON_PATHS_H_
#define AVEN_LINUX_SPACE_ICON_PATHS_H_

#include <algorithm>
#include <array>
#include <span>
#include <string_view>

namespace aven::linux_ui {

struct IconPoint {
  int x;
  int y;
};

// Original Linux line drawings on a 16-unit grid. A gap lifts the pen.
inline constexpr IconPoint kGap{-1, -1};
inline constexpr IconPoint kCircle[] = {{6, 3},   {10, 3},  {13, 6},
                                        {13, 10}, {10, 13}, {6, 13},
                                        {3, 10},  {3, 6},   {6, 3}};
inline constexpr IconPoint kHome[] = {{2, 8},  {8, 3},  {14, 8},  kGap,
                                      {4, 7},  {4, 13}, {7, 13},  {7, 10},
                                      {9, 10}, {9, 13}, {12, 13}, {12, 7}};
inline constexpr IconPoint kBriefcase[] = {
    {2, 6}, {14, 6}, {14, 13}, {2, 13}, {2, 6}, kGap,   {6, 6},
    {6, 3}, {10, 3}, {10, 6},  kGap,    {2, 9}, {14, 9}};
inline constexpr IconPoint kTerminal[] = {{2, 4},  {14, 4}, {14, 12}, {2, 12},
                                          {2, 4},  kGap,    {4, 6},   {6, 8},
                                          {4, 10}, kGap,    {8, 10},  {12, 10}};
inline constexpr IconPoint kGlobe[] = {
    {6, 2},   {10, 2}, {14, 6}, {14, 10}, {10, 14}, {6, 14}, {2, 10},
    {2, 6},   {6, 2},  kGap,    {8, 2},   {6, 6},   {6, 10}, {8, 14},
    {10, 10}, {10, 6}, {8, 2},  kGap,     {2, 8},   {14, 8}};
inline constexpr IconPoint kBook[] = {{3, 3},   {13, 3}, {13, 13}, {5, 13},
                                      {3, 11},  {3, 3},  kGap,     {3, 11},
                                      {13, 11}, kGap,    {6, 3},   {6, 11}};
inline constexpr IconPoint kHeart[] = {{8, 13}, {3, 8},  {2, 6},  {3, 4},
                                       {6, 4},  {8, 6},  {10, 4}, {13, 4},
                                       {14, 6}, {13, 8}, {8, 13}};
inline constexpr IconPoint kStar[] = {{8, 2},   {10, 6}, {14, 6}, {11, 9},
                                      {12, 13}, {8, 11}, {4, 13}, {5, 9},
                                      {2, 6},   {6, 6},  {8, 2}};
inline constexpr IconPoint kLeaf[] = {{3, 13}, {11, 5}, kGap,    {5, 11},
                                      {4, 8},  {6, 5},  {13, 3}, {12, 9},
                                      {9, 12}, {5, 11}};
inline constexpr IconPoint kPalette[] = {
    {2, 8},   {4, 4},  {8, 2},  {12, 3}, {14, 6}, {14, 8}, {11, 8}, {9, 10},
    {10, 13}, {7, 14}, {4, 13}, {2, 10}, {2, 8},  kGap,    {5, 7},  {5, 7},
    kGap,     {8, 5},  {8, 5},  kGap,    {11, 5}, {11, 5}};
inline constexpr IconPoint kGameController[] = {
    {4, 5},  {12, 5}, {14, 8}, {14, 11}, {13, 12}, {10, 10}, {6, 10}, {3, 12},
    {2, 11}, {2, 8},  {4, 5},  kGap,     {4, 8},   {7, 8},   kGap,    {5, 7},
    {5, 9},  kGap,    {10, 7}, {10, 7},  kGap,     {12, 8},  {12, 8}};
inline constexpr IconPoint kCoffee[] = {
    {3, 5},  {11, 5}, {11, 9}, {9, 11}, {5, 11}, {3, 9},  {3, 5},  kGap,
    {11, 6}, {14, 6}, {14, 8}, {11, 9}, kGap,    {2, 13}, {13, 13}};

struct SpaceIconPreset {
  std::string_view symbol;
  std::string_view name;
  std::span<const IconPoint> path;
};

inline constexpr auto kSpaceIcons = std::to_array<SpaceIconPreset>({
    {"circle.fill", "Circle", kCircle},
    {"house.fill", "Home", kHome},
    {"briefcase.fill", "Briefcase", kBriefcase},
    {"terminal", "Terminal", kTerminal},
    {"globe", "Globe", kGlobe},
    {"book.closed.fill", "Book", kBook},
    {"heart.fill", "Heart", kHeart},
    {"star.fill", "Star", kStar},
    {"leaf.fill", "Leaf", kLeaf},
    {"paintpalette.fill", "Palette", kPalette},
    {"gamecontroller.fill", "Game Controller", kGameController},
    {"cup.and.saucer.fill", "Coffee", kCoffee},
});

inline const SpaceIconPreset* FindSpaceIcon(std::string_view symbol) {
  const auto icon =
      std::ranges::find(kSpaceIcons, symbol, &SpaceIconPreset::symbol);
  return icon == kSpaceIcons.end() ? nullptr : &*icon;
}

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_SPACE_ICON_PATHS_H_
