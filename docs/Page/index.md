---
layout: default
title: Home Assistant controls for your Mac
description: Check sensors by room, see recent readings and control Home Assistant devices from the Mac menu bar.
---

<section class="hero">
  <div class="hero-copy">
    <p class="eyebrow">Home Assistant for Mac</p>
    <h1>Check a room or switch a light without opening your dashboard.</h1>
    <p class="lead">Connect your own Home Assistant. Pick the rooms and readings you want to see in the Mac menu bar, then open a sensor to see how its readings have changed.</p>
    <p class="actions"><a class="button" href="install.html">Get PearchHA</a><a class="button secondary" href="documentation.html">Read the documentation</a></p>
  </div>
  <figure class="hero-art">
    <img src="https://raw.githubusercontent.com/YunaBraska/pearch_ha/main/docs/images/panel.png" alt="PearchHA menu-bar panel showing a Home Assistant room and sensor values">
    <figcaption>Rooms and useful values stay one click away in the macOS menu bar.</figcaption>
  </figure>
</section>

<section class="section">
  <h2>Your rooms, readings and controls</h2>
  <p class="section-intro">Choose what appears in the panel. Keep a frequently used control close and leave the rest in your dashboard.</p>
  <div class="feature-grid">
    <article class="feature"><h3>Make rooms readable</h3><p>Group entities by room and choose the values, gauges, labels and units that make a quick glance useful.</p></article>
    <article class="feature"><h3>See the change, not just the number</h3><p>Open focused history previews and move from the last reading to a longer time range when something needs attention.</p></article>
    <article class="feature"><h3>Control a device</h3><p>Switch a light on or off from its room. The available controls depend on the device.</p></article>
  </div>
</section>

<section class="section">
  <h2>See how a sensor reading changes.</h2>
  <p class="section-intro">The panel shows a structured overview. Settings keep the detail available without making daily use feel like configuration work.</p>
  <div class="screenshot-grid">
    <figure><img src="https://raw.githubusercontent.com/YunaBraska/pearch_ha/main/docs/images/history.png" alt="PearchHA history view with a Home Assistant sensor chart"><figcaption>Inspect a useful history window without leaving the menu bar.</figcaption></figure>
    <figure><img src="https://raw.githubusercontent.com/YunaBraska/pearch_ha/main/docs/images/settings.png" alt="PearchHA settings window"><figcaption>Choose the rooms and entity behavior that belong in your everyday view.</figcaption></figure>
  </div>
</section>

<section class="section">
  <h2>Get PearchHA your way.</h2>
  <p class="section-intro">PearchHA supports macOS 13 and later and needs a reachable Home Assistant instance. Direct builds are Developer ID signed, notarized and can offer in-app updates.</p>
  <div class="install-options">
    <article class="install-option"><h3>{% include distribution-icon.html channel="opendmg" %} OpenDMG</h3><p>Install the Mac app from its published GitHub release.</p><a href="{{ site.opendmg_url }}">View PearchHA on OpenDMG</a></article>
    <article class="install-option"><h3>{% include distribution-icon.html channel="homebrew" %} Homebrew</h3><p>Install the macOS cask from the YunaBraska tap.</p><a href="install.html#homebrew">Install with Homebrew</a></article>
    <article class="install-option"><h3>{% include distribution-icon.html channel="github" %} GitHub download</h3><p>Choose the latest application archive when you prefer a direct installation.</p><a href="https://github.com/YunaBraska/pearch_ha/releases/latest">Download PearchHA</a></article>
  </div>
  <p><a href="install.html#planned-distribution">Planned distribution</a></p>
</section>
