#ifndef AVEN_WINDOWS_WINUI_FOLIO_PANEL_ART_H_
#define AVEN_WINDOWS_WINUI_FOLIO_PANEL_ART_H_

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include "SidebarStyle.h"

namespace aven::winui {

// Aven's GlanceEmptyState.swift and FolioIllustration.swift at fd86e931.
// Reuse the original 304 by 206 scene, with the ink stroke ending at the tip.
inline Viewbox FolioEmptyArt(bool dark) {
  std::wstring source =
      LR"(
<Viewbox xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
         IsHitTestVisible="False" MaxWidth="304" MaxHeight="206" Stretch="Uniform">
  <Canvas Width="304" Height="206">
    <Ellipse Canvas.Left="65" Canvas.Top="16" Width="174" Height="174">
      <Ellipse.Fill>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,0.72">
          <GradientStop Offset="0" Color="ZENITH"/>
          <GradientStop Offset="0.5" Color="TWILIGHT"/>
          <GradientStop Offset="1" Color="HORIZON"/>
        </LinearGradientBrush>
      </Ellipse.Fill>
    </Ellipse>
    <Ellipse Canvas.Left="96" Canvas.Top="92" Width="34" Height="34" Fill="#FFF2C7"/>
    <Path Fill="#5226336E" Data="M68.6,127.7 L88,113 122,134 159,106 197,130 224,104 237.9,116.7 A87,87 0 0 1 68.6,127.7Z"/>
    <Path Fill="#8F26336E" Data="M80,151.9 L112,132 140,144 194,111 234.5,130.6 A87,87 0 0 1 80,151.9Z"/>
    <Path Fill="#D226336E" Data="M72.6,138.5 L99,150 127,145 174,161 234.5,130.6 A87,87 0 0 1 72.6,138.5Z"/>
    <Path Stroke="#80FFFFFF" StrokeThickness="1.5" Data="M75,87 h29 M90,91 h18 M196,103 h37 M189,107 h21"/>
    <Path Fill="INK" Opacity="0.68" Data="M60,50l1.6,5.4 3.9,1.6 -3.9,1.6 -1.6,5.4 -1.6,-5.4 -3.9,-1.6 3.9,-1.6Z M250,91l1,2 2,1 -2,1 -1,2 -1,-2 -2,-1 2,-1Z"/>
    <Path Fill="#FF9900" Data="M267,75l2,6 4,2 -4,2 -2,6 -2,-6 -4,-2 4,-2Z"/>
    <Path Fill="White" Data="M122,40l1,3 2,1 -2,1 -1,3 -1,-3 -2,-1 2,-1Z M172,28l1,2 1,1 -1,1 -1,2 -1,-2 -1,-1 1,-1Z"/>
    <Path Stroke="INK" StrokeThickness="1.5" StrokeDashArray="2,3.3" Opacity="0.7"
          Data="M24,142 C67,136 74,101 51,106 C32,111 58,154 91,145 Q106,141 121,126"/>
    <Canvas Canvas.Left="161" Canvas.Top="102">
      <Canvas.RenderTransform><RotateTransform Angle="-11"/></Canvas.RenderTransform>
      <Path Canvas.Top="4" Fill="#385052AD" Data="M-44,-45 L44,-45 44,24 23,45 -44,45Z"/>
      <Path Data="M-44,-45 L44,-45 44,24 23,45 -44,45Z">
        <Path.Fill>
          <LinearGradientBrush StartPoint="0.2,0.2" EndPoint="0.8,1">
            <GradientStop Offset="0" Color="White"/><GradientStop Offset="1" Color="#DBE8FF"/>
          </LinearGradientBrush>
        </Path.Fill>
      </Path>
      <Path Stroke="#385052AD" StrokeThickness="1.8" StrokeDashArray="1,4.5556"
            Data="M-36,-35 h72 M-36,-25 h72 M-36,-15 h72 M-36,-5 h72 M-36,5 h72 M-36,15 h72 M-36,25 h52 M-36,35 h52"/>
      <Path Data="M23,45 V24 H44Z" Fill="#8FA8F7"/>
      <Path Stroke="#4263E0" StrokeThickness="3.5" StrokeStartLineCap="Round"
            Data="M-44,16 C-24,7 -3,-17 -14,-17 C-24,-17 -36,21 -21,15 C-5,9 -3,-13 11,7"/>
      <Canvas Canvas.Left="11" Canvas.Top="7">
        <Canvas.RenderTransform><RotateTransform Angle="-31"/></Canvas.RenderTransform>
        <Rectangle Canvas.Left="22" Canvas.Top="-10" Width="95" Height="20" RadiusX="5" RadiusY="5" Fill="#FF7570"/>
        <Path Fill="#FFE3AB" Data="M0,0 L23,-10 35,0 23,10Z"/>
        <Path Fill="#F0A678" Data="M0,0 L26,2 23,10Z"/>
        <Path Fill="#263880" Data="M0,0 L8,-3.5 8,3.5Z"/>
        <Path Fill="#FFE682" Data="M23,-10 H94 V-4 H26Z"/>
        <Path Fill="#FFB82E" Data="M26,-4 H94 V4 H26 L22,0Z"/>
        <Path Fill="#F57321" Data="M26,4 H94 V10 H23Z"/>
        <Rectangle Canvas.Left="93" Canvas.Top="-10" Width="10" Height="20">
          <Rectangle.Fill>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Offset="0" Color="White"/><GradientStop Offset="0.5" Color="#BDD4FF"/>
              <GradientStop Offset="1" Color="#6E80CC"/>
            </LinearGradientBrush>
          </Rectangle.Fill>
        </Rectangle>
      </Canvas>
    </Canvas>
  </Canvas>
</Viewbox>)";
  const auto color = [&](std::wstring_view key, const wchar_t* value) {
    for (auto at = source.find(key); at != std::wstring::npos;
         at = source.find(key))
      source.replace(at, key.size(), value);
  };
  color(L"ZENITH", dark ? L"#1F2661" : L"#63A8F7");
  color(L"TWILIGHT", dark ? L"#7066BA" : L"#C2D4FF");
  color(L"HORIZON", dark ? L"#F59478" : L"#FFCF99");
  color(L"INK", dark ? L"#FFFFFF" : L"#2B478F");
  auto art = Markup::XamlReader::Load(source).as<Viewbox>();
  Automation::AutomationProperties::SetAccessibilityView(
      art, Automation::Peers::AccessibilityView::Raw);
  return art;
}

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_FOLIO_PANEL_ART_H_
