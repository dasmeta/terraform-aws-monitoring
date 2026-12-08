# Input contract

`notification_actions = { alarm = optional(list(string)), ok = optional(list(string)), insufficient_data = optional(list(string)) }`, default `{}`. Null and omitted fields use sns_topic; empty lists suppress destinations. Existing enable flags still take precedence for alarm types that currently honor them.
