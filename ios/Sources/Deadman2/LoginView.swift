import SwiftUI
import UIKit

/// 动漫共和国登录（邮箱/手机号）+ 注册入口。
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isEmailMode = true
    @State private var account = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Picker("登录方式", selection: $isEmailMode) {
                    Text("邮箱登录").tag(true)
                    Text("手机号登录").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                VStack(spacing: 14) {
                    TextField(
                        isEmailMode ? "请输入邮箱帐号" : "请输入手机号码",
                        text: $account)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(isEmailMode ? .emailAddress : .phonePad)
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    SecureField("请输入密码", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                Button {
                    Task { await login() }
                } label: {
                    if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text("登录").fontWeight(.semibold)
                    }
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
                .disabled(isLoading || account.isEmpty || password.isEmpty)

                Text("登录后观看历史会记录到服务端，换设备也能接着看。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                NavigationLink("没有账号？去注册") { RegisterView() }
                    .font(.subheadline)

                Spacer()
            }
            .padding(.top, 24)
            .navigationTitle("登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if let saved = TokenStore.loadLogin() {
                    account = saved.account
                    isEmailMode = saved.account.contains("@")
                }
            }
        }
    }

    private func login() async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try await APIClient.shared.login(
                account: account.trimmingCharacters(in: .whitespaces),
                password: password)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

/// 注册：图形验证码 → 短信/邮箱验证码 → 注册（接口照旧工程）。
struct RegisterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var account = ""
    @State private var userName = ""
    @State private var password = ""
    @State private var captchaAnswer = ""
    @State private var captchaUUID = ""
    @State private var captchaImage: UIImage?
    @State private var smsCode = ""
    @State private var isLoading = false
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                field("邮箱或手机号", text: $account, keyboard: .emailAddress)
                field("昵称", text: $userName)
                SecureField("密码", text: $password)
                    .padding()
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 12) {
                    field("图形验证码答案", text: $captchaAnswer)
                    if let captchaImage {
                        Image(uiImage: captchaImage)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .onTapGesture { Task { await loadCaptcha() } }
                    } else {
                        Button("获取验证码图") { Task { await loadCaptcha() } }
                            .font(.subheadline)
                    }
                }
                HStack(spacing: 12) {
                    field("短信/邮箱验证码", text: $smsCode, keyboard: .numberPad)
                    Button("发送验证码") { Task { await sendCode() } }
                        .font(.subheadline)
                        .disabled(isLoading || account.isEmpty || captchaAnswer.isEmpty)
                }
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundColor(isError ? .red : .green)
                        .multilineTextAlignment(.center)
                }
                Button {
                    Task { await register() }
                } label: {
                    if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text("注册").fontWeight(.semibold)
                    }
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .disabled(
                    isLoading || account.isEmpty || userName.isEmpty
                        || password.isEmpty || smsCode.isEmpty)
            }
            .padding()
        }
        .navigationTitle("注册")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadCaptcha() }
    }

    private func field(
        _ placeholder: String, text: Binding<String>,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        TextField(placeholder, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .padding()
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func loadCaptcha() async {
        do {
            let captcha = try await APIClient.shared.fetchCaptcha()
            captchaUUID = captcha.uuid
            let base64 = captcha.image_base64
                .components(separatedBy: ",").last ?? captcha.image_base64
            if let data = Data(base64Encoded: base64) {
                captchaImage = UIImage(data: data)
            }
        } catch {
            message = "验证码图获取失败：\(error.localizedDescription)"
            isError = true
        }
    }

    private func sendCode() async {
        isLoading = true
        do {
            try await APIClient.shared.sendSmsCode(
                account: account.trimmingCharacters(in: .whitespaces),
                uuid: captchaUUID,
                dots: captchaAnswer.trimmingCharacters(in: .whitespaces))
            message = "验证码已发送"
            isError = false
        } catch {
            message = error.localizedDescription
            isError = true
            await loadCaptcha()
        }
        isLoading = false
    }

    private func register() async {
        isLoading = true
        do {
            _ = try await APIClient.shared.register(
                account: account.trimmingCharacters(in: .whitespaces),
                userName: userName.trimmingCharacters(in: .whitespaces),
                smsCode: smsCode.trimmingCharacters(in: .whitespaces),
                password: password)
            dismiss()
        } catch {
            message = error.localizedDescription
            isError = true
        }
        isLoading = false
    }
}
