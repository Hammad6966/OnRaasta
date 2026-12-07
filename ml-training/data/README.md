# Dataset provenance

The original data files and generated JSONL examples under this directory are offered under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). The draft contains invented symptom descriptions and no customer records. The model has a separate Apache-2.0 license.

| Portion | Count | Origin |
|---|---:|---|
| Seed renditions | 360 of 6,000 (6.0%) | AI-authored parallel English, Roman Urdu and Urdu-script descriptions of 120 scenario families |
| Template-generated | 5,109 of 6,000 (85.15%) | Seed descriptions with neutral contextual wrappers, including mixed English and Urdu forms |
| Spelling-augmented | 531 of 6,000 (8.85%) | Wrapped descriptions with a reproducible spelling change |
| Public-source or human-authored examples | 0 of 6,000 | No third-party text or independently annotated records were imported |
| Challenge | 56 extra | AI-authored separately from the generator, without reusing its wrappers |

The seed renditions are parallel drafts written for the same scenario. Their translations and paraphrases share the same family ID. No source sentence or automated translator was used outside those drafts. The generator marks spelling-altered samples separately even when they also have a template. The mixed subset contains English and Roman Urdu or Urdu script, including automotive terms and English reporting phrases. The short and long form distribution largely reflects wrappers and should be checked against field examples.

Every JSONL row records a stable ID, group, split, label, language, example kind, text, provenance, source, license and optional template ID. The challenge contains 44 known examples, six ambiguous descriptions and six out-of-domain requests. It is held apart from model fitting and checkpoint selection. The same authoring process produced both source files. Independent human review is still needed.

Before relying on these scores, ask bilingual reviewers and someone with automotive experience to check language and class boundaries, especially heat versus coolant loss, power supply versus other electrical faults, and crank/no-start symptoms. Add a larger, independently collected challenge set with consent and no identifying information. For public import, retain the source record ID and license, review redistribution rights, remove identifiers, map labels with explicit criteria, and assign translations and augmentations to the source’s group before splitting. [NHTSA datasets](https://www.nhtsa.gov/nhtsa-datasets-and-apis) are one candidate for English complaint language after those checks. They were not included in this draft.
