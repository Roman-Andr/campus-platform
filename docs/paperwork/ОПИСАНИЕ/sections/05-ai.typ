= 5. Описание применения генеративной модели

Результаты генеративных моделей проверяются автором; архитектурные решения, требования и приёмку принимает автор.

#figure(
  caption: [Применение генеративных моделей],
  table(
    columns: (5.2cm, 1fr, 1fr),
    align: (left + horizon, left + horizon, left + horizon),
    table.header([*Модель и источник*], [*Цели применения*], [*Способ применения*]),

    [Claude (Anthropic) в среде Claude Code, \ https://claude.com/claude-code],
    [Реализация задач, тесты, обзор кода; анализ аналогов и вычитка документов],
    [Задача с критериями приёмки, отдельная ветка; автотесты и обзор автором перед слиянием],

    [Codex (OpenAI), \ https://openai.com/codex],
    [Реализация отдельных задач и обзор кода],
    [Тот же порядок],

    [DeepSeek в среде DeepSeek Harness с терминальным интерфейсом dsh-TUI, \ https://github.com/deepseek-ai/deepseek-harness, \ https://github.com/ccch1mneyyy/dsh-TUI],
    [Реализация отдельных задач и обзор кода],
    [Тот же порядок],
  ),
)
