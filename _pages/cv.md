---
permalink: /cv/
title: "Curriculum Vitae"
seo_title: "Academic CV | Brian W. Locke, MD, MSCI"
description: "Academic appointments, training, funding, publications, presentations, teaching, and service for Brian W. Locke, MD, MSCI."
schema_type: "WebPage"
---
{% assign person = site.data.person %}
{% assign cv = site.data.cv %}
{% assign work = site.data.generated.work %}
{% assign publication_types = "journal-article,conference-paper,preprint,commentary,letter" | split: "," %}
{% assign presentation_types = "abstract,poster" | split: "," %}
<article class="site-container page page--cv">
  <header class="page-header">
    <h1>Curriculum Vitae</h1>
    <p class="cv-name">{{ person.name }}</p>
    {% include affiliations.html %}
    <p class="prose">This CV includes selected publications, conference abstracts, and posters. See <a href="/publications/">Publications</a> for journal articles, conference papers, preprints, commentaries, and letters. Additional records appear on <a href="{{ person.profiles.google_scholar }}">Google Scholar</a> and <a href="{{ person.profiles.orcid }}">ORCID</a>.</p>
    <nav class="anchor-index" aria-label="CV sections">
      <a href="#appointments">Appointments</a><a href="#training">Training</a><a href="#support">Research support</a><a href="#publications">Selected publications</a><a href="#registered-protocols">Protocols</a><a href="#datasets">Datasets</a><a href="#research-software">Research software</a><a href="#educational-resources">Educational resources</a><a href="#presentations">Conference abstracts and posters</a><a href="#teaching-and-curriculum">Teaching</a><a href="#service">Service</a><a href="#disclosure">Professional disclosure</a>
    </nav>
  </header>

  <section class="cv-section" id="appointments"><h2>Appointments and employment</h2>{% for item in cv.positions %}{% include cv-entry.html item=item %}{% endfor %}</section>
  <section class="cv-section" id="training"><h2>Education and training</h2>{% for item in cv.education %}{% include cv-entry.html item=item %}{% endfor %}{% for item in cv.training %}{% include cv-entry.html item=item %}{% endfor %}</section>
  <section class="cv-section" id="certifications"><h2>Certifications</h2><ul class="plain-list">{% for item in cv.certifications %}<li>{{ item.title }}</li>{% endfor %}</ul></section>
  <section class="cv-section" id="support"><h2>Research support</h2><h3>Current</h3>{% for item in cv.research_support.current %}{% include cv-entry.html item=item %}{% endfor %}<h3>Completed</h3>{% for item in cv.research_support.completed %}{% include cv-entry.html item=item %}{% endfor %}</section>
  <section class="cv-section" id="publications"><h2>Selected publications and preprints</h2><ol class="citation-list">{% for item in work.items %}{% if item.selected.cv and publication_types contains item.type %}{% include publication-citation.html item=item %}{% endif %}{% endfor %}</ol></section>
  <section class="cv-section" id="registered-protocols"><h2>Registered protocols</h2><ol class="citation-list">{% for item in work.items %}{% if item.selected.cv and item.type == "protocol" %}{% include publication-citation.html item=item %}{% endif %}{% endfor %}</ol></section>
  <section class="cv-section" id="datasets"><h2>Datasets and analysis resources</h2><ol class="citation-list">{% for item in work.items %}{% if item.selected.cv and item.type == "dataset" %}{% include publication-citation.html item=item %}{% endif %}{% endfor %}</ol></section>
  <section class="cv-section" id="research-software"><h2>Research software</h2><ol class="citation-list">{% for item in work.items %}{% if item.selected.cv and item.type == "software" %}{% include publication-citation.html item=item %}{% endif %}{% endfor %}</ol></section>
  <section class="cv-section" id="educational-resources"><h2>Educational resources</h2><ol class="citation-list">{% for item in work.items %}{% if item.selected.cv and item.type == "educational-resource" %}{% include publication-citation.html item=item %}{% endif %}{% endfor %}</ol></section>
  <section class="cv-section" id="presentations"><h2>Selected presentations</h2>{% for item in work.items %}{% if item.selected.cv and presentation_types contains item.type %}
    <article class="cv-entry" data-work-id="{{ item.id | escape }}"><p class="cv-entry__dates">{{ item.year }}</p><div>
      <h3>{{ item.title }}</h3>
      {% if item.authors %}<p>{{ item.authors }}</p>{% endif %}
      <p>{{ item.venue }}{% if item.location %}, {{ item.location }}{% endif %}</p>
      <p class="item-meta">{% include work-item-meta.html item=item %}</p>
      <p class="item-links">{% include work-item-links.html item=item %}</p>
    </div></article>
  {% endif %}{% endfor %}</section>
  <section class="cv-section" id="teaching-and-curriculum"><h2>Teaching and curriculum</h2>{% for item in cv.teaching %}<article class="cv-entry"><p class="cv-entry__dates">{{ item.dates }}</p><div><h3>{{ item.title }}</h3><p>{{ item.kind }} · {{ item.organization }}</p>{% if item.url %}<p><a href="{{ item.url }}">{{ item.link_label | default: "Source" }}</a></p>{% endif %}</div></article>{% endfor %}</section>
  <section class="cv-section" id="service"><h2>Service, honors, and peer review</h2><h3>Service</h3><ul class="plain-list">{% for item in cv.service %}<li>{{ item.title }}</li>{% endfor %}</ul><h3>Honors</h3>{% for item in cv.honors %}{% include cv-entry.html item=item %}{% endfor %}<h3>Peer review</h3><ul class="plain-list columns-list">{% for item in cv.peer_review %}<li>{{ item }}</li>{% endfor %}</ul></section>
  <section class="cv-section" id="disclosure"><h2>Professional disclosure</h2><p>{{ person.disclosure }}</p></section>
</article>
