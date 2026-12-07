{- | An ASCII account handle, for a relying party that cannot take a name as it
is written.

Forgejo is the one we have. It validates a handle as ASCII only --
@^[0-9a-zA-Z][-_0-9a-zA-Z]*$@, no doubled or trailing @-@ or @_@, and dots only
under @ALLOW_DOTS_IN_USERNAMES@, which is off -- and its auto-registration path
answers a bare 500 when a name fails, so a game username such as @푸른이@
locked its owner out of the forge with nothing on the page to say why.

A game username is any text at all, so it is transliterated rather than
filtered: @푸른이@ becomes @pureuni@ and @Ёлка@ becomes @Iolka@, a handle its
owner can still recognise as theirs.

Transliteration is many-to-one, which a unique username is not: @빛@ (light),
@빗@ (comb) and @빚@ (debt) all romanise to @bit@, and @Moé@ and @Moe@ to
@Moe@. Forgejo does not
dedupe -- @CreateUser@ returns @ErrUserAlreadyExist@ and the auto-registration
path shows the account-linking login, which wants a local password an
externally registered player has never had -- and this server cannot see what
handles exist over there anyway. So a derived handle is made unique here, by
carrying the account id: @bit-57@. Only a name needing no derivation is passed
through bare, and those are unique already.
-}
module Auth.OIDC.Handle (
  accountHandle,
  romanize,
  validHandle,
) where

import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Text qualified as T
import Relude
import Text.Unidecode (unidecode)

{- | The handle for a game username. @unique@ is what a derived one carries so
that two names romanising alike cannot land on the same one; it must be unique
per account and alphanumeric, which the account id is.
-}
accountHandle :: Text -> Text -> Text
accountHandle unique raw
  | validHandle raw = raw
  | validHandle derived = derived
  | otherwise = "user-" <> unique
 where
  -- A stem trimmed to leave room for the suffix, and trimmed again after:
  -- cutting one off mid-separator would otherwise double it.
  stem =
    T.dropWhileEnd separator
      $ T.take (maxLength - 1 - T.length unique)
      $ sanitize (romanize raw)
  derived = (if T.null stem then "user" else stem) <> "-" <> unique

{- | Latin for a name not written in it. Hangul is decomposed here because
'unidecode' has no entry for the block at all; everything else it knows --
Latin diacritics, Greek, Cyrillic, Hebrew, Arabic -- comes from its tables, and
what it does not know becomes nothing.
-}
romanize :: Text -> Text
romanize = T.concatMap \c -> fromMaybe (T.pack (unidecode c)) (hangulSyllable c)

{- | A syllable, by the arithmetic its block is built on: an initial, a medial
and an optional final, each in Revised Romanization. The contextual rules are
not applied -- @독립@ romanises to @dokrip@ where the standard writes @dongnip@
-- because a handle has only to be stable, ASCII and recognisable, and a rule
that reads across syllables is how it would stop being the first.
-}
hangulSyllable :: Char -> Maybe Text
hangulSyllable c
  | i < 0 || i > 11171 = Nothing
  | otherwise =
      Just
        $ at initials (i `div` 588)
        <> at medials (i `div` 28 `mod` 21)
        <> at finals (i `mod` 28)
 where
  i = ord c - 0xAC00
  at table n = fromMaybe "" (table !!? n)
  initials =
    ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"]
  medials =
    [ "a"
    , "ae"
    , "ya"
    , "yae"
    , "eo"
    , "e"
    , "yeo"
    , "ye"
    , "o"
    , "wa"
    , "wae"
    , "oe"
    , "yo"
    , "u"
    , "wo"
    , "we"
    , "wi"
    , "yu"
    , "eu"
    , "ui"
    , "i"
    ]
  finals =
    [ ""
    , "k"
    , "k"
    , "k"
    , "n"
    , "n"
    , "n"
    , "t"
    , "l"
    , "k"
    , "m"
    , "p"
    , "t"
    , "t"
    , "p"
    , "l"
    , "m"
    , "p"
    , "p"
    , "t"
    , "t"
    , "ng"
    , "t"
    , "t"
    , "k"
    , "t"
    , "p"
    , "t"
    ]

-- | Every other character becomes @-@, runs collapse, the edges are trimmed.
sanitize :: Text -> Text
sanitize =
  T.dropWhileEnd separator
    . T.take maxLength
    . T.dropWhile (not . handleChar)
    . collapse
    . T.map (\c -> if handleChar c || c == '_' then c else '-')
 where
  collapse = T.pack . go . T.unpack
  go = \case
    a : b : rest | separator a, separator b -> go ('-' : rest)
    a : rest -> a : go rest
    [] -> []

-- | Forgejo's @IsUsableUsername@, less the dots it is not configured to take.
validHandle :: Text -> Bool
validHandle h =
  and
    [ maybe False (handleChar . fst) (T.uncons h)
    , T.all (\c -> handleChar c || separator c) h
    , not (any (`T.isInfixOf` h) ["--", "-_", "_-", "__"])
    , not (any (`T.isSuffixOf` h) ["-", "_"])
    , T.length h <= 255
    , T.toLower h `notElem` reservedHandles
    ]

separator :: Char -> Bool
separator c = c == '-' || c == '_'

{- | Forgejo itself only has the column's 255, but its own sign-up form says 40
and a handle is read by people.
-}
maxLength :: Int
maxLength = 40

handleChar :: Char -> Bool
handleChar c = isAsciiLower c || isAsciiUpper c || isDigit c

-- | @reservedUsernames@, @models\/user\/user.go@, as of Forgejo 15.0.12.
reservedHandles :: [Text]
reservedHandles =
  [ "."
  , ".."
  , "-"
  , ".well-known"
  , "admin"
  , "api"
  , "assets"
  , "attachments"
  , "avatar"
  , "avatars"
  , "captcha"
  , "explore"
  , "favicon.ico"
  , "forgejo-actions"
  , "ghost"
  , "gitea-actions"
  , "issues"
  , "login"
  , "manifest.json"
  , "metrics"
  , "milestones"
  , "notifications"
  , "org"
  , "pulls"
  , "repo"
  , "repo-avatars"
  , "report_abuse"
  , "robots.txt"
  , "sitemap.xml"
  , "ssh_info"
  , "swagger.v1.json"
  , "user"
  , "v2"
  ]
