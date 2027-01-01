//! Who runs this installation, for people who have no account yet. This is the only thing
//! that strangers can read, so it holds only what the host wrote for them, and whether
//! nobody has an account yet.

use reqwest::Url;
use serde::Serialize;

use crate::{
    App,
    auth::ClientAddress,
    error::{Error, Result, invalid},
    extract::Json,
    own_login, setup, text,
};

const YOUNGEST_AGE: u8 = 16;

/// The project owner chose the age that a server starts with. The app states it. Nobody is
/// asked for their age, and nothing about it is stored.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct About {
    pub host_name: Option<String>,
    pub host_contact: Option<String>,
    pub youngest_age: u8,
    pub privacy_url: Option<String>,
}

impl Default for About {
    fn default() -> Self {
        Self { host_name: None, host_contact: None, youngest_age: YOUNGEST_AGE, privacy_url: None }
    }
}

impl About {
    /// `setting` finds what the host wrote for a name.
    pub fn read(
        setting: impl Fn(&str) -> std::result::Result<Option<String>, String>,
    ) -> std::result::Result<Self, String> {
        let line = |name: &str, max| {
            let checked = setting(name)?.map(|value| text::line(name, &value, max)).transpose();
            checked.map_err(explain)
        };
        const AGE: &str = "NULL9_YOUNGEST_AGE";
        let youngest_age = match setting(AGE)? {
            None => YOUNGEST_AGE,
            Some(age) => age
                .parse()
                .ok()
                .filter(|age| (1..=99).contains(age))
                .ok_or_else(|| format!("{AGE} must be a whole number from 1 to 99"))?,
        };
        Ok(Self {
            host_name: line("NULL9_HOST_NAME", 60)?,
            host_contact: line("NULL9_HOST_CONTACT", 200)?,
            youngest_age,
            privacy_url: line("NULL9_PRIVACY_URL", 500)?
                .map(|url| web_address(&url))
                .transpose()
                .map_err(explain)?,
        })
    }
}

fn explain(error: Error) -> String {
    match error {
        Error::Invalid(message) => message,
        other => format!("{other:?}"),
    }
}

/// Written the way a browser reads it, so that a name with look-alike letters shows as
/// what it is.
fn web_address(typed: &str) -> Result<String> {
    let url = Url::parse(typed).ok().filter(|url| {
        url.scheme() == "https"
            && url.has_host()
            && url.username().is_empty()
            && url.password().is_none()
            // Browsers and apps disagree about where such an address leads.
            && !typed.contains(['\\', ' '])
    });
    match url {
        Some(url) => Ok(url.into()),
        None => invalid(
            "NULL9_PRIVACY_URL must be a web address that starts with https:// and has no user \
             name or password in it",
        ),
    }
}

#[derive(Serialize)]
pub struct Shown {
    #[serde(flatten)]
    about: About,
    needs_setup: bool,
    /// How many other machines hold a copy of everything that this server can read.
    spares: usize,
    /// Another way to sign in, if there is one.
    login_service: Option<own_login::Shown>,
}

pub async fn show(
    app: axum::extract::State<App>,
    ClientAddress(address): ClientAddress,
) -> Result<Json<Shown>> {
    app.limits.stranger(address)?;
    let needs_setup = setup::is_needed(&app).await?;
    let spares = app.config.spare.as_ref().map_or(0, |spare| spare.count());
    let login_service = own_login::show_strangers(&app).await?;
    Ok(Json(Shown { about: app.config.about.clone(), needs_setup, spares, login_service }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(name: &str, value: &str) -> std::result::Result<About, String> {
        About::read(|asked| Ok((asked == name).then(|| value.to_owned())))
    }

    #[test]
    fn a_server_starts_with_the_chosen_age_and_nothing_else() {
        let about = About::read(|_| Ok(None)).unwrap();
        assert_eq!(about, About::default());
        assert_eq!(about.youngest_age, 16);
    }

    #[test]
    fn what_the_host_wrote_is_checked() {
        let contact = "a'b\"$(id)#\\ <x@example.org>";
        let about = read("NULL9_HOST_CONTACT", contact).unwrap();
        assert_eq!(about.host_contact.unwrap(), contact);
        assert_eq!(read("NULL9_YOUNGEST_AGE", "13").unwrap().youngest_age, 13);
        let longest = "x".repeat(60);
        assert_eq!(read("NULL9_HOST_NAME", &longest).unwrap().host_name.unwrap(), longest);
        for (name, wrong) in [
            ("NULL9_HOST_NAME", "x".repeat(61).as_str()),
            ("NULL9_HOST_NAME", "Ann\nBen"),
            ("NULL9_HOST_NAME", "Ann\u{202E}nnA"),
            ("NULL9_HOST_CONTACT", "x".repeat(201).as_str()),
            ("NULL9_YOUNGEST_AGE", "0"),
            ("NULL9_YOUNGEST_AGE", "100"),
            ("NULL9_YOUNGEST_AGE", "sixteen"),
            ("NULL9_YOUNGEST_AGE", "15.5"),
        ] {
            let error = read(name, wrong).unwrap_err();
            assert!(error.contains(name), "{error}");
        }
    }

    #[test]
    fn the_privacy_notice_is_an_honest_web_address() {
        let shown =
            |typed| read("NULL9_PRIVACY_URL", typed).map(|about| about.privacy_url.unwrap());
        assert_eq!(shown("https://example.org/privacy").unwrap(), "https://example.org/privacy");
        // The first letter is Cyrillic.
        assert_eq!(shown("https://еxample.org/").unwrap(), "https://xn--xample-2of.org/");
        for wrong in [
            "http://example.org/",
            "example.org/privacy",
            "javascript:alert(1)",
            "https://",
            "https://bank.example@evil.example/",
            "https://a:b@example.org/",
            "https://a.example\\@b.example/",
            "https://example.org/a b",
        ] {
            assert!(shown(wrong).unwrap_err().contains("NULL9_PRIVACY_URL"), "{wrong}");
        }
    }
}
