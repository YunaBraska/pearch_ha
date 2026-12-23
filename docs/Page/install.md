---
layout: default
title: Get PearchHA
planned_channels: [apple-store, setapp]
description: Install PearchHA from Homebrew or a signed direct macOS download.
---

<header class="page-heading">
  <p class="eyebrow">Get PearchHA</p>
  <h1>Install PearchHA on your Mac.</h1>
  <p>PearchHA supports macOS 13 and later. You also need a reachable Home Assistant instance that you are allowed to access.</p>
</header>

<section id="homebrew" class="install-step">
  <h2>{% include distribution-icon.html channel="homebrew" %} Homebrew for macOS</h2>
  <pre><code>brew install --cask yunabraska/tap/pearchha</code></pre>
  <p>Can’t find the app? <a href="https://github.com/YunaBraska/homebrew-tap#homebrew-cannot-find-the-app">Check which package list Homebrew uses</a>.</p>
</section>

<section class="install-step">
  <h2>{% include distribution-icon.html channel="github" %} GitHub download</h2>
  <p>Download the latest application archive and move <code>PearchHA.app</code> to Applications. Direct releases are Developer ID signed and notarized. After installation, PearchHA can offer signed Sparkle updates.</p>
  <p><a class="button" href="https://github.com/YunaBraska/pearch_ha/releases/latest">Download the latest release</a></p>
</section>

<section id="opendmg" class="install-step">
  <h2>{% include distribution-icon.html channel="opendmg" %} OpenDMG for macOS</h2>
  <p>Use OpenDMG on macOS 14 or later to install PearchHA from its official GitHub release.</p>
  <p><a class="button" href="{{ site.opendmg_url }}">View PearchHA on OpenDMG</a></p>
</section>

{% include distribution-plans.html %}
