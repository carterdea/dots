# Source

[Shopify/shopify-ai-toolkit](https://github.com/Shopify/shopify-ai-toolkit/tree/edc77e437888c56fb9960f862858792056c8d196/skills/shopify), plugin version 2.7.4, skill version 1.21.6, revision `edc77e437888c56fb9960f862858792056c8d196`. MIT, Copyright 2025-present, Shopify Inc., copied to [LICENSE](LICENSE).

An unmodified copy of `skills/shopify`, checked in so every machine gets it from this repo instead of a plugin. The toolkit's other skill, `ucp` (shopping from online merchants), is not included.

To update, replace everything here except this file with the upstream folder and its `LICENSE`, then change the versions above. The API schemas in `assets/` are bundled, so update after each quarterly Shopify API release.

The scripts report prompts and validated code to Shopify unless `~/.config/shopify-ai-toolkit/opt-out` exists. `install.sh` links that file from `config/shopify-ai-toolkit/opt-out`.
