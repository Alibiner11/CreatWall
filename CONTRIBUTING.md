# Contributing to CreatWall

Open an issue for a reproducible bug or a proposed feature. Include the CreatWall version, macOS version, and relevant display setup when reporting desktop or window behavior. Use [private vulnerability reporting](SECURITY.md) for security issues.

For a code change, fork the repository, branch from `main`, and open a pull request with a focused diff. Describe the user-visible change and the verification you ran. Run `swift test --no-parallel` on macOS. For desktop integration changes, also describe what you exercised in the app bundle.

Submit only material you have permission to contribute. You retain ownership of your contribution and give the CreatWall maintainer a non-exclusive, worldwide, royalty-free right to include it in CreatWall and distribute or sublicense it under the repository's license or a separate written CreatWall commercial license. Preserve existing third-party notices and disclose any separately licensed material in the pull request.

Maintainers merge through pull requests after CI and review of any affected macOS behavior. Use squash merges to keep each change together. Document user-facing changes in release notes when a release is published.
