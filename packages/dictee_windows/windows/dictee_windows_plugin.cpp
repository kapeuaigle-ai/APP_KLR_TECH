// Dictée vocale continue sous Windows.
//
// Moteur principal : Windows.Media.SpeechRecognition (WinRT), session
// continue de dictée en français. C'est le moteur de la « Reconnaissance
// vocale en ligne » de Windows, bien plus fidèle que l'ancien SAPI.
// Il exige que ce réglage soit activé (sinon erreur 0x80045509) : on se
// rabat alors sur SAPI, avec le reconnaisseur de la langue demandée.
//
// Toute la reconnaissance tourne sur un fil dédié (appartement MTA, où les
// appels WinRT bloquants sont permis). Les évènements reviennent sur le fil
// de la plateforme par un message posté à la fenêtre principale : le canal
// Flutter ne doit être appelé que depuis ce fil.

#include "include/dictee_windows/dictee_windows_plugin_c_api.h"

#include <windows.h>
#include <sapi.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Media.SpeechRecognition.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cwctype>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

// Début du module du plugin (fourni par l'éditeur de liens).
extern "C" IMAGE_DOS_HEADER __ImageBase;

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Canal = flutter::MethodChannel<EncodableValue>;
using Resultat = flutter::MethodResult<EncodableValue>;
namespace sr = winrt::Windows::Media::SpeechRecognition;
using winrt::Windows::Globalization::Language;

constexpr UINT kMessageReveil = WM_APP + 0x2D1;
// « The speech privacy policy was not accepted » : la reconnaissance vocale
// en ligne est désactivée dans les réglages de Windows.
constexpr HRESULT kConfidentialiteRefusee = static_cast<HRESULT>(0x80045509);

// File de tâches à exécuter sur le fil de la plateforme.
class Pont {
 public:
  void Fixer(HWND fenetre) {
    std::lock_guard<std::mutex> verrou(mutex_);
    fenetre_ = fenetre;
    if (!fenetre_) file_.clear();
  }

  void Poster(std::function<void()> tache) {
    std::lock_guard<std::mutex> verrou(mutex_);
    if (!fenetre_) return;
    file_.push_back(std::move(tache));
    PostMessage(fenetre_, kMessageReveil, 0, 0);
  }

  // Sur le fil de la plateforme.
  void Executer() {
    std::deque<std::function<void()>> taches;
    {
      std::lock_guard<std::mutex> verrou(mutex_);
      taches.swap(file_);
    }
    for (auto& tache : taches) tache();
  }

 private:
  std::mutex mutex_;
  HWND fenetre_ = nullptr;
  std::deque<std::function<void()>> file_;
};

// Envoie évènements et réponses vers Dart. Chaque écoute a un numéro : les
// évènements tardifs d'une écoute annulée ou remplacée sont ignorés.
class Emetteur {
 public:
  Emetteur(std::shared_ptr<Pont> pont, Canal* canal)
      : pont_(std::move(pont)), canal_(canal) {}

  int Nouvelle() { return ++generation_; }

  void Emettre(int generation, const char* methode, EncodableValue valeur) {
    if (generation != generation_.load()) return;
    Canal* canal = canal_;
    std::string nom(methode);
    pont_->Poster([canal, nom, valeur] {
      canal->InvokeMethod(nom, std::make_unique<EncodableValue>(valeur));
    });
  }

  void Repondre(std::shared_ptr<Resultat> resultat, EncodableValue valeur) {
    pont_->Poster([resultat, valeur] { resultat->Success(valeur); });
  }

  void Echouer(std::shared_ptr<Resultat> resultat, std::string code,
               std::string message) {
    pont_->Poster(
        [resultat, code, message] { resultat->Error(code, message); });
  }

 private:
  std::shared_ptr<Pont> pont_;
  Canal* canal_;
  std::atomic<int> generation_{0};
};

std::wstring EnMinuscules(std::wstring texte) {
  std::transform(texte.begin(), texte.end(), texte.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  std::replace(texte.begin(), texte.end(), L'_', L'-');
  return texte;
}

std::string Raison(sr::SpeechRecognitionResultStatus statut) {
  switch (statut) {
    case sr::SpeechRecognitionResultStatus::Success:
      return "ok";
    case sr::SpeechRecognitionResultStatus::UserCanceled:
      return "annule";
    case sr::SpeechRecognitionResultStatus::TimeoutExceeded:
    case sr::SpeechRecognitionResultStatus::PauseLimitExceeded:
      return "silence";
    case sr::SpeechRecognitionResultStatus::NetworkFailure:
      return "reseau";
    case sr::SpeechRecognitionResultStatus::MicrophoneUnavailable:
      return "micro";
    default:
      return "autre";
  }
}

// Libère ce que porte un évènement SAPI (équivalent de SpClearEvent).
void LibererEvenement(SPEVENT& evenement) {
  if (!evenement.lParam) return;
  switch (evenement.elParamType) {
    case SPET_LPARAM_IS_OBJECT:
    case SPET_LPARAM_IS_TOKEN:
      reinterpret_cast<IUnknown*>(evenement.lParam)->Release();
      break;
    case SPET_LPARAM_IS_POINTER:
    case SPET_LPARAM_IS_STRING:
      CoTaskMemFree(reinterpret_cast<void*>(evenement.lParam));
      break;
    default:
      break;
  }
}

template <typename T>
void Liberer(T*& objet) {
  if (objet) {
    objet->Release();
    objet = nullptr;
  }
}

// Le moteur de reconnaissance, sur son fil à lui.
class Moteur {
 public:
  explicit Moteur(std::shared_ptr<Emetteur> emetteur)
      : emetteur_(std::move(emetteur)) {
    evenementTache_ = CreateEvent(nullptr, FALSE, FALSE, nullptr);
    fil_ = std::thread([this] { Boucle(); });
  }

  ~Moteur() {
    Ajouter([this] { quitter_ = true; });
    if (fil_.joinable()) fil_.join();
    CloseHandle(evenementTache_);
  }

  void Ajouter(std::function<void()> tache) {
    {
      std::lock_guard<std::mutex> verrou(mutex_);
      taches_.push_back(std::move(tache));
    }
    SetEvent(evenementTache_);
  }

  void Demarrer(const std::string& langue, std::shared_ptr<Resultat> resultat) {
    const int generation = emetteur_->Nouvelle();
    FermerWinrt(true);
    AnnulerSapi();

    bool confidentialite = false;
    if (DemarrerWinrt(langue, generation, confidentialite)) {
      emetteur_->Repondre(resultat, EncodableValue(EncodableMap{
          {EncodableValue("moteur"), EncodableValue("winrt")},
          {EncodableValue("confidentialite"), EncodableValue(false)},
      }));
      return;
    }
    if (PreparerSapi(langue) && DemarrerSapi(generation)) {
      emetteur_->Repondre(resultat, EncodableValue(EncodableMap{
          {EncodableValue("moteur"), EncodableValue("sapi")},
          {EncodableValue("confidentialite"), EncodableValue(confidentialite)},
      }));
      return;
    }
    emetteur_->Echouer(resultat,
                       confidentialite ? "confidentialite" : "indisponible",
                       "Aucun moteur de reconnaissance vocale n'a démarré.");
  }

  void Arreter(std::shared_ptr<Resultat> resultat) {
    FermerWinrt(false);
    ArreterSapi();
    emetteur_->Repondre(resultat, EncodableValue());
  }

  void Annuler(std::shared_ptr<Resultat> resultat) {
    emetteur_->Nouvelle();
    FermerWinrt(true);
    AnnulerSapi();
    emetteur_->Repondre(resultat, EncodableValue());
  }

 private:
  void Boucle() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    while (!quitter_) {
      HANDLE attentes[2] = {evenementTache_, evenementSapi_};
      WaitForMultipleObjects(evenementSapi_ ? 2 : 1, attentes, FALSE, INFINITE);
      LireSapi();
      std::deque<std::function<void()>> taches;
      {
        std::lock_guard<std::mutex> verrou(mutex_);
        taches.swap(taches_);
      }
      for (auto& tache : taches) tache();
    }
    emetteur_->Nouvelle();
    FermerWinrt(true);
    FermerSapi();
    winrt::uninit_apartment();
  }

  // ---------- WinRT ----------

  // Langue de dictée installée la plus proche de [voulue] (exacte, sinon
  // même langue). nullptr : langue vocale du système.
  static Language ChoisirLangue(const std::string& voulue) {
    const std::wstring cible = EnMinuscules(std::wstring(winrt::to_hstring(voulue)));
    Language exacte{nullptr};
    Language proche{nullptr};
    for (auto const& langue : sr::SpeechRecognizer::SupportedTopicLanguages()) {
      const std::wstring etiquette = EnMinuscules(std::wstring(langue.LanguageTag()));
      if (etiquette == cible) {
        exacte = langue;
      } else if (!proche && cible.size() >= 2 &&
                 etiquette.compare(0, 2, cible, 0, 2) == 0) {
        proche = langue;
      }
    }
    return exacte ? exacte : proche;
  }

  bool DemarrerWinrt(const std::string& langue, int generation,
                     bool& confidentialite) {
    try {
      const Language choisie = ChoisirLangue(langue);
      sr::SpeechRecognizer reconnaisseur =
          choisie ? sr::SpeechRecognizer(choisie) : sr::SpeechRecognizer();
      reconnaisseur.Constraints().Append(sr::SpeechRecognitionTopicConstraint(
          sr::SpeechRecognitionScenario::Dictation, L"dictee"));
      const auto compilation = reconnaisseur.CompileConstraintsAsync().get();
      if (compilation.Status() != sr::SpeechRecognitionResultStatus::Success) {
        reconnaisseur.Close();
        return false;
      }

      auto session = reconnaisseur.ContinuousRecognitionSession();
      // La session ne s'arrête pas d'elle-même à la moindre pause : c'est
      // le manager qui décide de la fin.
      session.AutoStopSilenceTimeout(std::chrono::minutes(10));

      auto emetteur = emetteur_;
      session.ResultGenerated(
          [emetteur, generation](
              sr::SpeechContinuousRecognitionSession const&,
              sr::SpeechContinuousRecognitionResultGeneratedEventArgs const& args) {
            const auto resultat = args.Result();
            if (resultat.Status() != sr::SpeechRecognitionResultStatus::Success) return;
            const std::string texte = winrt::to_string(resultat.Text());
            if (!texte.empty()) {
              emetteur->Emettre(generation, "phrase", EncodableValue(texte));
            }
          });
      reconnaisseur.HypothesisGenerated(
          [emetteur, generation](
              sr::SpeechRecognizer const&,
              sr::SpeechRecognitionHypothesisGeneratedEventArgs const& args) {
            emetteur->Emettre(generation, "partiel",
                              EncodableValue(winrt::to_string(args.Hypothesis().Text())));
          });
      session.Completed(
          [emetteur, generation](
              sr::SpeechContinuousRecognitionSession const&,
              sr::SpeechContinuousRecognitionCompletedEventArgs const& args) {
            emetteur->Emettre(generation, "niveau", EncodableValue(0.0));
            emetteur->Emettre(generation, "fin", EncodableValue(Raison(args.Status())));
          });
      reconnaisseur.StateChanged(
          [emetteur, generation](
              sr::SpeechRecognizer const&,
              sr::SpeechRecognizerStateChangedEventArgs const& args) {
            switch (args.State()) {
              case sr::SpeechRecognizerState::SpeechDetected:
              case sr::SpeechRecognizerState::SoundStarted:
                emetteur->Emettre(generation, "niveau", EncodableValue(7.0));
                break;
              case sr::SpeechRecognizerState::SoundEnded:
              case sr::SpeechRecognizerState::Idle:
                emetteur->Emettre(generation, "niveau", EncodableValue(0.0));
                break;
              default:
                break;
            }
          });

      session.StartAsync().get();
      reconnaisseur_ = reconnaisseur;
      return true;
    } catch (winrt::hresult_error const& e) {
      if (e.code() == kConfidentialiteRefusee) confidentialite = true;
      return false;
    } catch (...) {
      return false;
    }
  }

  // [annuler] : abandonne la phrase en cours ; sinon elle est encore
  // reconnue et rendue avant la fin.
  void FermerWinrt(bool annuler) {
    if (!reconnaisseur_) return;
    try {
      auto session = reconnaisseur_.ContinuousRecognitionSession();
      if (annuler) {
        session.CancelAsync().get();
      } else {
        session.StopAsync().get();
      }
    } catch (...) {
      // Session déjà terminée (silence prolongé, panne) : rien à arrêter.
    }
    try {
      reconnaisseur_.Close();
    } catch (...) {
    }
    reconnaisseur_ = nullptr;
  }

  // ---------- SAPI (secours) ----------

  // Reconnaisseur SAPI installé pour [langue] (codes de langue Windows).
  static ISpObjectToken* TrouverReconnaisseurSapi(const std::string& langue) {
    const std::wstring l = EnMinuscules(std::wstring(winrt::to_hstring(langue)));
    const wchar_t* attribut = nullptr;
    if (l.rfind(L"fr", 0) == 0) {
      attribut = L"Language=40C";
    } else if (l.rfind(L"en-gb", 0) == 0) {
      attribut = L"Language=809";
    } else if (l.rfind(L"en", 0) == 0) {
      attribut = L"Language=409";
    }
    if (!attribut) return nullptr;

    ISpObjectTokenCategory* categorie = nullptr;
    if (FAILED(CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_ALL,
                                IID_PPV_ARGS(&categorie)))) {
      return nullptr;
    }
    ISpObjectToken* jeton = nullptr;
    if (SUCCEEDED(categorie->SetId(SPCAT_RECOGNIZERS, FALSE))) {
      IEnumSpObjectTokens* liste = nullptr;
      if (SUCCEEDED(categorie->EnumTokens(attribut, nullptr, &liste)) && liste) {
        liste->Next(1, &jeton, nullptr);
        liste->Release();
      }
    }
    categorie->Release();
    return jeton;
  }

  bool PreparerSapi(const std::string& langue) {
    if (grammaireSapi_ && langue == langueSapi_) return true;
    FermerSapi();
    if (FAILED(CoCreateInstance(CLSID_SpInprocRecognizer, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&reconnaisseurSapi_)))) {
      return false;
    }
    if (ISpObjectToken* jeton = TrouverReconnaisseurSapi(langue)) {
      reconnaisseurSapi_->SetRecognizer(jeton);
      jeton->Release();
    }
    const ULONGLONG interets = SPFEI(SPEI_RECOGNITION) | SPFEI(SPEI_HYPOTHESIS) |
                               SPFEI(SPEI_SOUND_START) | SPFEI(SPEI_SOUND_END);
    const bool pret =
        SUCCEEDED(CoCreateInstance(CLSID_SpMMAudioIn, nullptr, CLSCTX_INPROC_SERVER,
                                   IID_PPV_ARGS(&audioSapi_))) &&
        SUCCEEDED(reconnaisseurSapi_->SetInput(audioSapi_, TRUE)) &&
        SUCCEEDED(reconnaisseurSapi_->CreateRecoContext(&contexteSapi_)) &&
        SUCCEEDED(contexteSapi_->SetInterest(interets, interets)) &&
        SUCCEEDED(contexteSapi_->SetNotifyWin32Event()) &&
        SUCCEEDED(contexteSapi_->CreateGrammar(0, &grammaireSapi_)) &&
        SUCCEEDED(grammaireSapi_->LoadDictation(nullptr, SPLO_STATIC));
    if (!pret) {
      FermerSapi();
      return false;
    }
    evenementSapi_ = contexteSapi_->GetNotifyEventHandle();
    langueSapi_ = langue;
    return true;
  }

  bool DemarrerSapi(int generation) {
    generationSapi_ = generation;
    reconnaisseurSapi_->SetRecoState(SPRST_ACTIVE);
    if (FAILED(grammaireSapi_->SetDictationState(SPRS_ACTIVE))) return false;
    sapiActif_ = true;
    return true;
  }

  void LireSapi() {
    if (!contexteSapi_) return;
    SPEVENT evenement;
    ULONG lus = 0;
    while (contexteSapi_->GetEvents(1, &evenement, &lus) == S_OK && lus == 1) {
      if (sapiActif_) TraiterEvenementSapi(evenement);
      LibererEvenement(evenement);
    }
  }

  void TraiterEvenementSapi(const SPEVENT& evenement) {
    switch (evenement.eEventId) {
      case SPEI_RECOGNITION:
      case SPEI_HYPOTHESIS: {
        if (evenement.elParamType != SPET_LPARAM_IS_OBJECT || !evenement.lParam) break;
        auto* resultat = reinterpret_cast<ISpRecoResult*>(evenement.lParam);
        LPWSTR texte = nullptr;
        if (SUCCEEDED(resultat->GetText(static_cast<ULONG>(SP_GETWHOLEPHRASE),
                                        static_cast<ULONG>(SP_GETWHOLEPHRASE), TRUE,
                                        &texte, nullptr)) &&
            texte) {
          const std::string utf8 = winrt::to_string(std::wstring_view(texte));
          CoTaskMemFree(texte);
          if (!utf8.empty()) {
            emetteur_->Emettre(generationSapi_,
                               evenement.eEventId == SPEI_RECOGNITION ? "phrase" : "partiel",
                               EncodableValue(utf8));
          }
        }
        break;
      }
      case SPEI_SOUND_START:
        emetteur_->Emettre(generationSapi_, "niveau", EncodableValue(7.0));
        break;
      case SPEI_SOUND_END:
        emetteur_->Emettre(generationSapi_, "niveau", EncodableValue(0.0));
        break;
      default:
        break;
    }
  }

  void ArreterSapi() {
    if (!sapiActif_) return;
    // La phrase en cours est encore reconnue : on laisse au moteur un
    // instant pour la rendre avant de couper.
    reconnaisseurSapi_->SetRecoState(SPRST_INACTIVE);
    const ULONGLONG limite = GetTickCount64() + 1500;
    while (GetTickCount64() < limite) {
      if (WaitForSingleObject(evenementSapi_, 150) == WAIT_OBJECT_0) LireSapi();
    }
    LireSapi();
    grammaireSapi_->SetDictationState(SPRS_INACTIVE);
    sapiActif_ = false;
    emetteur_->Emettre(generationSapi_, "niveau", EncodableValue(0.0));
    emetteur_->Emettre(generationSapi_, "fin", EncodableValue("ok"));
  }

  void AnnulerSapi() {
    if (!sapiActif_) return;
    sapiActif_ = false;
    grammaireSapi_->SetDictationState(SPRS_INACTIVE);
    reconnaisseurSapi_->SetRecoState(SPRST_INACTIVE_WITH_PURGE);
    LireSapi();
  }

  void FermerSapi() {
    AnnulerSapi();
    evenementSapi_ = nullptr;  // appartient au contexte SAPI
    Liberer(grammaireSapi_);
    Liberer(contexteSapi_);
    Liberer(reconnaisseurSapi_);
    Liberer(audioSapi_);
    langueSapi_.clear();
  }

  std::shared_ptr<Emetteur> emetteur_;
  std::mutex mutex_;
  std::deque<std::function<void()>> taches_;
  HANDLE evenementTache_ = nullptr;
  bool quitter_ = false;

  sr::SpeechRecognizer reconnaisseur_{nullptr};

  ISpRecognizer* reconnaisseurSapi_ = nullptr;
  ISpAudio* audioSapi_ = nullptr;
  ISpRecoContext* contexteSapi_ = nullptr;
  ISpRecoGrammar* grammaireSapi_ = nullptr;
  HANDLE evenementSapi_ = nullptr;
  std::string langueSapi_;
  bool sapiActif_ = false;
  int generationSapi_ = 0;

  std::thread fil_;  // en dernier : démarre une fois le reste initialisé
};

// Fenêtre invisible, réservée aux messages, créée sur le fil de la
// plateforme : ce qu'on lui poste y est traité par la boucle de messages de
// l'application. (Le délégué de la fenêtre principale ne reçoit pas les
// messages postés avec les versions récentes de Flutter.)
constexpr wchar_t kClasseFenetre[] = L"KlrTechDicteeWindows";

LRESULT CALLBACK ProcedureFenetre(HWND fenetre, UINT message, WPARAM w, LPARAM l) {
  if (message == kMessageReveil) {
    if (auto* pont = reinterpret_cast<Pont*>(GetWindowLongPtr(fenetre, GWLP_USERDATA))) {
      pont->Executer();
    }
    return 0;
  }
  return DefWindowProc(fenetre, message, w, l);
}

HWND CreerFenetreMessages(Pont* pont) {
  const HINSTANCE module = reinterpret_cast<HINSTANCE>(&__ImageBase);
  WNDCLASSW classe{};
  classe.lpfnWndProc = ProcedureFenetre;
  classe.hInstance = module;
  classe.lpszClassName = kClasseFenetre;
  RegisterClassW(&classe);  // échoue sans dommage si déjà inscrite
  HWND fenetre = CreateWindowExW(0, kClasseFenetre, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                 nullptr, module, nullptr);
  if (fenetre) SetWindowLongPtr(fenetre, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(pont));
  return fenetre;
}

class DicteeWindowsPlugin : public flutter::Plugin {
 public:
  explicit DicteeWindowsPlugin(flutter::PluginRegistrarWindows* registrar)
      : pont_(std::make_shared<Pont>()) {
    canal_ = std::make_unique<Canal>(registrar->messenger(), "klr_tech/dictee_windows",
                                     &flutter::StandardMethodCodec::GetInstance());
    canal_->SetMethodCallHandler(
        [this](const flutter::MethodCall<EncodableValue>& appel,
               std::unique_ptr<Resultat> resultat) { Traiter(appel, std::move(resultat)); });
    fenetre_ = CreerFenetreMessages(pont_.get());
    pont_->Fixer(fenetre_);
    moteur_ = std::make_unique<Moteur>(std::make_shared<Emetteur>(pont_, canal_.get()));
  }

  ~DicteeWindowsPlugin() override {
    pont_->Fixer(nullptr);
    moteur_.reset();
    if (fenetre_) DestroyWindow(fenetre_);
  }

 private:
  void Traiter(const flutter::MethodCall<EncodableValue>& appel,
               std::unique_ptr<Resultat> resultat) {
    std::shared_ptr<Resultat> r(std::move(resultat));
    if (!fenetre_) {
      r->Error("indisponible", "Fenêtre de messages impossible à créer.");
      return;
    }
    Moteur* moteur = moteur_.get();
    const std::string& methode = appel.method_name();
    if (methode == "demarrer") {
      std::string langue;
      if (const auto* args = std::get_if<EncodableMap>(appel.arguments())) {
        const auto it = args->find(EncodableValue("langue"));
        if (it != args->end()) {
          if (const auto* texte = std::get_if<std::string>(&it->second)) langue = *texte;
        }
      }
      moteur->Ajouter([moteur, langue, r] { moteur->Demarrer(langue, r); });
    } else if (methode == "arreter") {
      moteur->Ajouter([moteur, r] { moteur->Arreter(r); });
    } else if (methode == "annuler") {
      moteur->Ajouter([moteur, r] { moteur->Annuler(r); });
    } else {
      r->NotImplemented();
    }
  }

  std::shared_ptr<Pont> pont_;
  std::unique_ptr<Canal> canal_;
  std::unique_ptr<Moteur> moteur_;
  HWND fenetre_ = nullptr;
};

}  // namespace

void DicteeWindowsPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows_registrar->AddPlugin(std::make_unique<DicteeWindowsPlugin>(windows_registrar));
}
