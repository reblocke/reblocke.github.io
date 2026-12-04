---
permalink: /work/
title: "Work"
seo_title: "Respiratory Failure Research & Software | Brian W. Locke"
description: "Research, publications, software, and teaching by Brian W. Locke on hypercapnic respiratory failure, respiratory measurement, clinical data, and prediction."
schema_type: "CollectionPage"
---
{% assign work = site.data.generated.work %}
{% assign respiratory_topic = work.topics | where: "id", "hypercapnic-respiratory-failure" | first %}
<article class="site-container page page--work">
  <header class="page-header prose">
    <h1>Work</h1>
    <p>Browse selected projects by subject. Each entry links to the paper, code, or teaching materials available for that project.</p>
    <p>See <a href="/publications/">Publications</a> for papers and preprints or the <a href="/cv/#presentations">CV for conference abstracts and posters</a>.{% if respiratory_topic %} Explore the collection on <a href="{{ respiratory_topic.permalink }}">{{ respiratory_topic.title }}</a>.{% endif %}</p>
    <nav class="anchor-index" aria-label="Work sections">
      {% for section in work.sections %}<a href="#{{ section.key }}">{{ section.title }}</a>{% endfor %}
    </nav>
  </header>

  {% for section in work.sections %}
    <section class="work-section" id="{{ section.key }}">
      <h2>{{ section.title }}</h2>
      {% assign section_items = work.items | where: "section", section.key | where_exp: "item", "item.selected.work" %}
      {% assign first_items = section_items %}
      {% assign heading = "h3" %}
      {% if section.key == "teaching-resources" %}
        <h3>Courses, workshops, and teaching tools</h3>
        {% assign first_items = section_items | where: "type", "educational-resource" %}
        {% assign heading = "h4" %}
      {% endif %}
      {% for item in first_items %}
        {% include work-list-item.html item=item heading=heading %}
      {% endfor %}
      {% assign section_repositories = work.repositories | where: "section", section.key %}
      {% for repo in section_repositories %}
        {% if repo.selected_work and repo.display_with == nil %}
          <article class="work-item">
            <p class="item-meta">{{ repo.artifact_type }}{% if repo.analysis_language %} · {{ repo.analysis_language }}{% endif %}</p>
            <{{ heading }}>{{ repo.title }}</{{ heading }}>
            <p class="prose">{{ repo.summary | default: repo.data_availability }}</p>
            <p class="item-links">
              {% if repo.live_url %}<a href="{{ repo.live_url }}">{{ repo.live_label }}</a>{% endif %}
              <a href="https://github.com/{{ repo.repository }}">{% if section.key == "teaching-resources" %}Teaching materials on GitHub{% else %}Repository{% endif %}</a>
            </p>
          </article>
        {% endif %}
      {% endfor %}
      {% if section.key == "teaching-resources" %}
        <h3>Studies of medical education</h3>
        {% for item in section_items %}
          {% unless item.type == "educational-resource" %}{% include work-list-item.html item=item heading=heading %}{% endunless %}
        {% endfor %}
      {% endif %}
    </section>
  {% endfor %}
  <p class="catalog-link">Use the <a href="/research-repositories/">public research repository catalog</a> to find code and see which data are available for each project.</p>
</article>
