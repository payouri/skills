#!/usr/bin/env bash
# Prints every review thread, review body and conversation comment of a PR as JSON.
# Usage: pr-comments.sh <PR number>
set -euo pipefail
n="$1"
read -r owner repo < <(gh repo view --json owner,name --jq '"\(.owner.login) \(.name)"')
gh api graphql -F owner="$owner" -F repo="$repo" -F n="$n" -f query='
query($owner:String!,$repo:String!,$n:Int!){repository(owner:$owner,name:$repo){pullRequest(number:$n){
  reviewThreads(first:100){nodes{id isResolved isOutdated path line
    comments(first:50){nodes{author{login} body url createdAt}}}}
  reviews(first:100){nodes{author{login} state body url submittedAt}}
  comments(first:100){nodes{author{login} body url createdAt}}
}}}' --jq '.data.repository.pullRequest | {
  threads: [.reviewThreads.nodes[] | {id, isResolved, isOutdated, path, line, comments: .comments.nodes}],
  reviews: [.reviews.nodes[] | select(.body != "")],
  comments: .comments.nodes
}'
